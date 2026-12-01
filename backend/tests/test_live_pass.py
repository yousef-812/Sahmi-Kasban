from datetime import UTC, datetime, timedelta

import pytest
from sqlalchemy.orm import Session

from app.services.auth import register_user
from app.services.live_pass import buy_live_pass, has_live_pass
from app.services.wallet import InsufficientBalanceError, get_wallet_account


def _user(db: Session):
    user, _ = register_user(
        db, email="livepass@example.com", password="StrongPass123", display_name="Live"
    )
    db.commit()
    return user


def test_pass_is_per_day_idempotent_and_runs_out(db_session: Session) -> None:
    user = _user(db_session)
    start = get_wallet_account(db_session, user.id).balance_points
    day1 = datetime(2026, 12, 6, 9, 0, tzinfo=UTC)
    assert not has_live_pass(db_session, user, moment=day1)
    first = buy_live_pass(db_session, user, moment=day1)
    again = buy_live_pass(db_session, user, moment=day1)
    db_session.commit()
    assert first.id == again.id
    assert has_live_pass(db_session, user, moment=day1)
    assert get_wallet_account(db_session, user.id).balance_points == start - 100
    assert not has_live_pass(db_session, user, moment=day1 + timedelta(days=1))

    for i in range(1, 20):
        try:
            buy_live_pass(db_session, user, moment=day1 + timedelta(days=i))
        except InsufficientBalanceError:
            db_session.rollback()
            break
    else:
        pytest.fail("balance never ran out")
