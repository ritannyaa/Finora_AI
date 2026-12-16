"""
Minimal in-memory stand-in for the supabase-py query builder — just the
calls the backend uses (select / insert / upsert / update / delete with
eq, neq, in_, gte, lte, gt, is_, not_, order, range, limit, maybe_single). Enough to test
database flows without a network or a real project.
"""

import uuid
from typing import Dict, List


class _Result:
    def __init__(self, data):
        self.data = data


class _Query:
    def __init__(self, db: 'FakeSupabase', table: str):
        self.db, self.table = db, table
        self.op, self.payload = 'select', None
        self.filters = []
        self._range = None
        self._order = None
        self._negate = False
        self._single = None

    # operations
    def select(self, *_args, **_kw):
        self.op = 'select'
        return self

    def insert(self, rows):
        self.op, self.payload = 'insert', rows if isinstance(rows, list) else [rows]
        return self

    def upsert(self, rows, on_conflict='', ignore_duplicates=False, **_kw):
        self.op = 'upsert'
        self.payload = rows if isinstance(rows, list) else [rows]
        self.conflict = [c.strip() for c in on_conflict.split(',') if c.strip()]
        self.ignore = ignore_duplicates
        return self

    def update(self, values):
        self.op, self.payload = 'update', values
        return self

    def delete(self):
        self.op = 'delete'
        return self

    # filters
    def _f(self, fn):
        neg, self._negate = self._negate, False
        self.filters.append((lambda r: not fn(r)) if neg else fn)
        return self

    def eq(self, col, val):
        return self._f(lambda r: r.get(col) == val)

    def neq(self, col, val):
        return self._f(lambda r: r.get(col) != val)

    def in_(self, col, vals):
        vals = set(vals)
        return self._f(lambda r: r.get(col) in vals)

    def gte(self, col, val):
        return self._f(lambda r: r.get(col) is not None and str(r.get(col)) >= str(val))

    def lte(self, col, val):
        return self._f(lambda r: r.get(col) is not None and str(r.get(col)) <= str(val))

    def gt(self, col, val):
        return self._f(lambda r: r.get(col) is not None and r.get(col) > val)

    def is_(self, col, val):
        return self._f(lambda r: r.get(col) is None if val == 'null' else r.get(col) == val)

    def contains(self, col, vals):
        return self._f(lambda r: set(vals) <= set(r.get(col) or []))

    @property
    def not_(self):
        self._negate = True
        return self

    def order(self, col, desc=False):
        self._order = (col, desc)
        return self

    def range(self, start, end):
        self._range = (start, end)
        return self

    def limit(self, n):
        self._range = (0, n - 1)
        return self

    def maybe_single(self):
        self._single = 'maybe'
        return self

    def single(self):
        self._single = 'single'
        return self

    def _match(self, rows):
        return [r for r in rows if all(f(r) for f in self.filters)]

    def execute(self):
        rows = self.db.tables.setdefault(self.table, [])
        if self.op == 'insert':
            out = []
            for r in self.payload:
                row = {'id': str(uuid.uuid4()), **r}
                rows.append(row)
                out.append(dict(row))
            return _Result(out)
        if self.op == 'upsert':
            out = []
            for r in self.payload:
                existing = next((x for x in rows if self.conflict
                                 and all(x.get(c) == r.get(c) for c in self.conflict)), None)
                if existing is None:
                    row = {'id': str(uuid.uuid4()), **r}
                    rows.append(row)
                    out.append(dict(row))
                elif not self.ignore:
                    existing.update(r)  # only the columns sent, like ON CONFLICT DO UPDATE
                    out.append(dict(existing))
            return _Result(out)
        hits = self._match(rows)
        if self.op == 'update':
            for r in hits:
                r.update(self.payload)
            return _Result([dict(r) for r in hits])
        if self.op == 'delete':
            self.db.tables[self.table] = [r for r in rows if r not in hits]
            return _Result([dict(r) for r in hits])
        if self._order:
            col, desc = self._order
            hits = sorted(hits, key=lambda r: str(r.get(col) or ''), reverse=desc)
        if self._range:
            hits = hits[self._range[0]:self._range[1] + 1]
        if self._single:
            if not hits and self._single == 'single':
                raise RuntimeError('single() found no rows')
            return _Result(dict(hits[0]) if hits else None)
        return _Result([dict(r) for r in hits])


class FakeSupabase:
    def __init__(self):
        self.tables: Dict[str, List[Dict]] = {}

    def table(self, name):
        return _Query(self, name)
