"""
Re-normalize and re-categorize existing raw_transactions rows with the new
pipeline (merchant aliases, keyword rules, cache, optional AI), and recompute
fingerprints in the new format so future imports dedupe against old rows.

Rows a user categorized by hand (category_source = 'user') keep their category.

    venv/bin/python -m backend.scripts.backfill_transactions            # dry run
    venv/bin/python -m backend.scripts.backfill_transactions --apply
    venv/bin/python -m backend.scripts.backfill_transactions --apply --ai   # also ask AI for the rest
    venv/bin/python -m backend.scripts.backfill_transactions --user <uuid>

Also fills merchant identity (method + confidence) and Review-inbox flags
(unknown merchant, uncertain category, possible duplicate, unmatched refund)
for rows that were never reviewed. Rows a user already reviewed keep their
review status.

Requires backend/migrations/001_transaction_pipeline.sql and
002_feature_enhancements.sql to be applied.
"""

import argparse
import os
import sys
from collections import Counter, defaultdict
from datetime import date

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
for p in (PROJECT_ROOT, os.path.join(PROJECT_ROOT, 'data', 'ingestion')):
    if p not in sys.path:
        sys.path.insert(0, p)

from db_client import supabase  # noqa: E402
from backend.pipelines.transaction import ParsedTransaction, fingerprint_base  # noqa: E402
from backend.pipelines import merchants, categorize  # noqa: E402
from backend.services.file_import_service import compute_review_flags, is_refund  # noqa: E402

PAGE = 1000


def fetch_rows(user_id=None):
    rows, start = [], 0
    while True:
        q = supabase.table('raw_transactions').select(
            'id, user_id, raw_text, description, amount, transaction_date, direction, '
            'payment_method, category, category_source, fingerprint, source, reference_id, '
            'merchant_raw, review_status, extraction_method'
        )
        if user_id:
            q = q.eq('user_id', user_id)
        batch = q.order('id').range(start, start + PAGE - 1).execute().data or []
        rows.extend(batch)
        if len(batch) < PAGE:
            return rows
        start += PAGE


def to_txn(row):
    if not row.get('amount') or not row.get('transaction_date'):
        return None
    return ParsedTransaction(
        amount=float(row['amount']),
        transaction_date=date.fromisoformat(str(row['transaction_date'])[:10]),
        direction=row.get('direction') or 'debit',
        source=row.get('source') or 'backfill',   # real source: duplicate checks compare sources
        description=row.get('description') or row.get('raw_text') or '',
        merchant_raw=row.get('merchant_raw') or row.get('raw_text'),
        payment_method=row.get('payment_method'),
        reference_id=row.get('reference_id'),
        extraction_method=row.get('extraction_method') or 'rules',
    )


def find_refund_in(txn, rows):
    from backend.services.file_import_service import find_refund_origin
    return find_refund_origin(txn, rows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--apply', action='store_true', help='write changes (default: dry run)')
    ap.add_argument('--ai', action='store_true', help='use AI for rows the rules cannot categorize')
    ap.add_argument('--user', help='only this user id')
    args = ap.parse_args()

    rows = fetch_rows(args.user)
    print(f'{len(rows)} rows fetched')

    by_user = defaultdict(list)
    for row in rows:
        txn = to_txn(row)
        if txn:
            merchants.apply(txn)
            by_user[row['user_id']].append((row, txn))

    no_ai = (lambda items, uid: None)
    before, after, sources, changes = Counter(), Counter(), Counter(), []
    flagged = Counter()
    updates = []
    for user_id, pairs in by_user.items():
        auto = [(r, t) for r, t in pairs if r.get('category_source') != 'user']
        categorize.categorize_batch([t for _, t in auto], user_id, ai_fn=None if args.ai else no_ai)

        # Candidate rows for duplicate / refund matching, in the shape the
        # import pipeline uses (already-normalized identities).
        stored = [{
            'id': r['id'], 'raw_text': t.display_name, 'amount': t.amount,
            'transaction_date': t.transaction_date, 'direction': t.direction,
            'source': r.get('source'), 'merchant_key': t.merchant_key,
            'counterparty_type': t.counterparty_type, 'reference_id': r.get('reference_id'),
            'merchant_confidence': t.merchant_confidence,
        } for r, t in pairs]

        occurrences = Counter()
        for row, txn in pairs:
            base = fingerprint_base(txn)
            occurrences[base] += 1
            update = {
                'raw_text': txn.display_name,
                'merchant_key': txn.merchant_key,
                'counterparty_type': txn.counterparty_type,
                'fingerprint': f'{base}#{occurrences[base]}',
                'merchant_match_method': txn.merchant_match_method,
                'merchant_confidence': round(txn.merchant_confidence or 0, 2),
                'is_refund': is_refund(txn),
            }
            if not row.get('merchant_raw'):
                update['merchant_raw'] = row.get('raw_text')
            if row.get('category_source') == 'user':
                txn.category_source, txn.category_confidence = 'user', 1.0
            if row.get('review_status') is None:
                others = [s for s in stored if s['id'] != row['id']]
                # Only earlier rows count as "the original" of a duplicate pair
                earlier = [s for s in others if (s['transaction_date'], s['id']) < (txn.transaction_date, row['id'])]
                reasons, details = compute_review_flags(txn, earlier, [], in_batch_repeat=False)
                if 'unmatched_refund' in reasons and find_refund_in(txn, others):
                    reasons.remove('unmatched_refund')
                links = {k: (details.pop(k, None) or {}).get('id') for k in ('duplicate_of', 'refund_of')}
                if is_refund(txn) and not links['refund_of']:
                    origin = find_refund_in(txn, others)
                    links['refund_of'] = origin['id'] if origin else None
                update.update({
                    'review_reasons': reasons,
                    'review_details': details or None,
                    'review_status': 'pending' if reasons else None,
                    'duplicate_of': links['duplicate_of'],
                    'refund_of': links['refund_of'],
                })
                if reasons:
                    flagged[tuple(reasons)] += 1
            before[row.get('category') or 'none'] += 1
            if row.get('category_source') == 'user':
                after[row.get('category') or 'none'] += 1
                sources['user (kept)'] += 1
            else:
                update.update({
                    'category': txn.category,
                    'category_confidence': txn.category_confidence,
                    'category_source': txn.category_source,
                })
                after[txn.category] += 1
                sources[txn.category_source] += 1
                if txn.category != row.get('category') and len(changes) < 25:
                    changes.append(f"  {row.get('raw_text', '')[:28]:<28} {str(row.get('category')):<14} -> "
                                   f"{txn.category:<14} ({txn.category_source}) as {txn.display_name}")
            updates.append((row['id'], update))

    print('\nCategory distribution (before -> after):')
    for cat in sorted(set(before) | set(after)):
        print(f'  {cat:<14} {before.get(cat, 0):>5} -> {after.get(cat, 0):>5}')
    print('\nCategorized by:', dict(sources))
    print('\nReview flags (new):', {', '.join(k): v for k, v in flagged.items()} or 'none')
    print('\nSample changes:')
    print('\n'.join(changes) or '  (none)')

    if not args.apply:
        print(f'\nDry run — {len(updates)} rows would be updated. Re-run with --apply to write.')
        return

    done = 0
    for row_id, update in updates:
        supabase.table('raw_transactions').update(update).eq('id', row_id).execute()
        done += 1
    print(f'\nUpdated {done} rows.')


if __name__ == '__main__':
    main()
