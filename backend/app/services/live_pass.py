"""Daily live-prices pass paid with wallet coins.

One pass = one Cairo calendar day of live prices. It is a normal wallet debit
(entry_type "live_pass") with a per-user-per-day transaction id, so buying twice
on the same day is idempotent and needs no new table.
"""

from __future__ import annotations

from datetime import UTC, date, datetime
from zoneinfo import ZoneInfo

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import User, WalletEntry
from app.services.wallet import debit_points


def cairo_today(moment: datetime | None = None) -> date:
    zone = ZoneInfo(get_settings().market_timezone)
    return (moment or datetime.now(UTC)).astimezone(zone).date()


def _transaction_id(user: User, day: date) -> str:
    return f"live-pass:{user.id}:{day.isoformat()}"


def has_live_pass(db: Session, user: User, *, moment: datetime | None = None) -> bool:
    entry = db.scalar(
        select(WalletEntry).where(
            WalletEntry.transaction_id == _transaction_id(user, cairo_today(moment)),
            WalletEntry.status == "confirmed",
        )
    )
    return entry is not None


def buy_live_pass(db: Session, user: User, *, moment: datetime | None = None) -> WalletEntry:
    """Debit the day pass; raises InsufficientBalanceError when coins run out."""
    day = cairo_today(moment)
    return debit_points(
        db,
        user_id=user.id,
        amount_points=get_settings().live_pass_cost_points,
        transaction_id=_transaction_id(user, day),
        entry_type="live_pass",
        reference_type="live_pass",
        reference_id=day.isoformat(),
        details={"day": day.isoformat()},
    )
