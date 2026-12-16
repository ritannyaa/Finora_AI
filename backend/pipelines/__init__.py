"""
Transaction processing pipeline.

    extraction (extract_sms / extract_statement, rule-based; ai_extract only
    as a flagged fallback)  ->  merchants.normalize  ->  categorize  ->  save

Every source produces a `ParsedTransaction` (see transaction.py).
"""
