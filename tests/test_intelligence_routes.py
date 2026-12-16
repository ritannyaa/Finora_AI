from datetime import date, timedelta

import pytest
from fastapi.testclient import TestClient

from backend.main import app
from backend.middleware.auth_middleware import get_current_user
from backend.services import financial_agent as fa
from tests.intel_helpers import install_fake_db

FUTURE = (date.today() + timedelta(days=300)).isoformat()


@pytest.fixture
def db(monkeypatch):
    fake = install_fake_db(monkeypatch)
    fake.tables['user_profiles'] = [{'id': 'user-a', 'alert_preferences': {}}, {'id': 'user-b', 'alert_preferences': {}}]
    monkeypatch.setattr(fa, '_ai', lambda: None)
    return fake


@pytest.fixture
def as_user():
    def set_user(uid):
        app.dependency_overrides[get_current_user] = lambda: {'id': uid}
        return TestClient(app)
    yield set_user
    app.dependency_overrides.clear()


def test_every_new_endpoint_requires_authentication():
    client = TestClient(app)
    for method, path in [('get', '/forecast/cash-flow'), ('get', '/goals/'), ('post', '/goals/'),
                         ('get', '/alerts/'), ('post', '/alerts/scan'), ('get', '/agent/insights'),
                         ('post', '/agent/simulate'), ('post', '/agent/ask')]:
        assert getattr(client, method)(path).status_code in (401, 403), path


def test_goal_validation(db, as_user):
    c = as_user('user-a')
    past = (date.today() - timedelta(days=1)).isoformat()
    far = (date.today() + timedelta(days=365 * 31)).isoformat()
    for body in [{'name': 'x', 'target_amount': 0, 'target_date': FUTURE},
                 {'name': 'x', 'target_amount': 1000, 'target_date': past},
                 {'name': 'x', 'target_amount': 1000, 'target_date': far},
                 {'name': '   ', 'target_amount': 1000, 'target_date': FUTURE},
                 {'name': 'x', 'target_amount': 200_000_000, 'target_date': FUTURE}]:
        assert c.post('/goals/', json=body).status_code == 422, body
    gid = c.post('/goals/', json={'name': 'Laptop', 'target_amount': 100000, 'target_date': FUTURE}).json()['id']
    assert c.post(f'/goals/{gid}/contributions', json={'amount': 0}).status_code == 422
    assert c.post(f'/goals/{gid}/contributions', json={'amount': 10.001}).status_code == 422
    tomorrow = (date.today() + timedelta(days=1)).isoformat()
    assert c.post(f'/goals/{gid}/contributions', json={'amount': 10, 'contributed_on': tomorrow}).status_code == 422
    assert c.patch(f'/goals/{gid}', json={'target_amount': None}).status_code == 422
    assert c.patch(f'/goals/{gid}', json={'status': 'achieved'}).status_code == 422  # only active/paused by hand


def test_goal_lifecycle_and_cross_user_isolation(db, as_user):
    a = as_user('user-a')
    goal = a.post('/goals/', json={'name': 'Laptop', 'target_amount': 100000, 'target_date': FUTURE}).json()
    gid = goal['id']
    assert goal['progress']['required_monthly'] > 0
    r = a.post(f'/goals/{gid}/contributions', json={'amount': 2500, 'client_request_id': 'tap-0001'})
    assert r.status_code == 200 and r.json()['goal']['progress']['saved'] == 2500.0
    assert a.post(f'/goals/{gid}/contributions', json={'amount': 2500, 'client_request_id': 'tap-0001'}).json()['duplicate']
    assert a.post(f'/goals/{gid}/contributions', json={'amount': -9999}).status_code == 400

    b = as_user('user-b')
    assert b.get(f'/goals/{gid}').status_code == 404
    assert b.get(f'/goals/{gid}/plan').status_code == 404
    assert b.patch(f'/goals/{gid}', json={'name': 'mine now'}).status_code == 404
    assert b.post(f'/goals/{gid}/contributions', json={'amount': 5}).status_code == 404
    assert b.delete(f'/goals/{gid}').status_code == 404
    assert b.get('/goals/').json()['goals'] == []

    a = as_user('user-a')
    assert a.get(f'/goals/{gid}').json()['name'] == 'Laptop'
    assert a.delete(f'/goals/{gid}').status_code == 200
    assert a.get('/goals/').json()['goals'] == []


def test_alerts_are_private(db, as_user):
    db.tables['financial_alerts'] = [{'id': 'al-1', 'user_id': 'user-a', 'kind': 'anomaly', 'type': 'large_transaction',
                                      'severity': 'high', 'title': 't', 'message': 'm', 'evidence': {},
                                      'dedupe_key': 'k', 'status': 'new', 'created_at': '2026-12-01'}]
    b = as_user('user-b')
    assert b.get('/alerts/').json()['count'] == 0
    assert b.post('/alerts/al-1/dismiss').status_code == 404
    a = as_user('user-a')
    assert a.get('/alerts/unread-count').json()['unread'] == 1
    assert a.post('/alerts/al-1/dismiss').json()['status'] == 'dismissed'
    assert a.get('/alerts/').json()['count'] == 0                     # dismissed is not "active"
    assert a.put('/alerts/preferences', json={'sensitivity': 'extreme'}).status_code == 422
    assert a.put('/alerts/preferences', json={'sensitivity': 'high'}).json()['sensitivity'] == 'high'


def test_simulation_validation_and_read_only(db, as_user):
    c = as_user('user-a')
    assert c.post('/agent/simulate', json={'type': 'lottery', 'amount': 5}).status_code == 422
    assert c.post('/agent/simulate', json={'type': 'one_time_purchase', 'amount': -5}).status_code == 422
    past = (date.today() - timedelta(days=2)).isoformat()
    assert c.post('/agent/simulate', json={'type': 'one_time_purchase', 'amount': 5, 'date': past}).status_code == 422
    r = c.post('/agent/simulate', json={'type': 'one_time_purchase', 'amount': 50000})
    assert r.status_code == 200 and r.json()['hypothetical'] is True and r.json()['verdict'] == 'unknown'
    q = c.post('/agent/ask', json={'question': 'Will buying a laptop affect my bills?'}).json()
    assert q['understood'] is False and q['clarification']
    assert c.post('/agent/ask', json={'question': 'x' * 600}).status_code == 422


def test_forecast_endpoint_without_data_is_honest(db, as_user):
    r = as_user('user-a').get('/forecast/cash-flow')
    assert r.status_code == 200
    body = r.json()
    assert body['mode'] == 'net_change' and body['insufficient_history'] is True and body['confidence'] == 'low'
    assert as_user('user-a').get('/forecast/cash-flow?horizon_days=500').status_code == 422


class _NoMigrationDB:
    """A database where migration 003 was never run."""
    def __init__(self, inner):
        self.inner = inner

    def table(self, name):
        if name in ('financial_goals', 'goal_contributions', 'financial_alerts'):
            raise Exception(f'relation "public.{name}" does not exist')
        return self.inner.table(name)


def test_missing_migration_returns_a_clear_503_not_a_crash(db, as_user, monkeypatch):
    import db_client
    monkeypatch.setattr(db_client, 'supabase', _NoMigrationDB(db))
    c = as_user('user-a')
    r = c.get('/goals/')
    assert r.status_code == 503 and '003_intelligence_features.sql' in r.json()['detail']
    assert c.get('/alerts/').status_code == 503
    assert c.get('/forecast/cash-flow').status_code == 200  # forecast does not depend on 003
    ins = c.get('/agent/insights')
    assert ins.status_code == 200 and ins.json()['stored'] is False
