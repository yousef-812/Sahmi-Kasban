"""In-memory fan-out of per-symbol price ticks.

One upstream source (TradingView today, a Younit stream later) publishes quotes
into the hub. The hub keeps the latest tick per ticker, coalesces updates and
flushes at most one tick per ticker per flush interval to every subscriber.
Slow subscribers never block the source: their queue drops the oldest batch.
"""

from __future__ import annotations

import asyncio
import logging
import time
from collections.abc import Iterable
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any, Protocol

logger = logging.getLogger(__name__)

TICK_QUEUE_MAXSIZE = 32


class _QuoteLike(Protocol):
    ticker: str
    current_price: float | None
    change: float | None
    change_percent: float | None
    volume: float | None


@dataclass(frozen=True)
class Tick:
    ticker: str
    price: float
    change: float | None
    change_percent: float | None
    volume: float | None
    ts: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "ticker": self.ticker,
            "price": self.price,
            "change": self.change,
            "change_percent": self.change_percent,
            "volume": self.volume,
            "ts": self.ts,
        }


@dataclass(eq=False)
class TickSubscription:
    tickers: frozenset[str] | None  # None = every ticker
    queue: asyncio.Queue[list[Tick]] = field(
        default_factory=lambda: asyncio.Queue(maxsize=TICK_QUEUE_MAXSIZE)
    )

    def offer(self, batch: list[Tick]) -> None:
        if self.tickers is not None:
            batch = [t for t in batch if t.ticker in self.tickers]
        if not batch:
            return
        while True:
            try:
                self.queue.put_nowait(batch)
                return
            except asyncio.QueueFull:
                try:
                    self.queue.get_nowait()
                except asyncio.QueueEmpty:
                    pass


class TickHub:
    def __init__(self) -> None:
        self._latest: dict[str, Tick] = {}
        self._dirty: dict[str, Tick] = {}
        self._subscriptions: set[TickSubscription] = set()
        self._task: asyncio.Task[None] | None = None
        self._external_at: float = 0.0
        self._user_sockets: dict[str, int] = {}

    def mark_external(self) -> None:
        """Record that the primary (Younit) source just delivered data."""
        self._external_at = time.monotonic()

    def external_fresh(self, max_age: float = 30.0) -> bool:
        return self._external_at > 0 and time.monotonic() - self._external_at <= max_age

    @property
    def subscriber_count(self) -> int:
        return len(self._subscriptions)

    def latest(self, ticker: str | None = None) -> list[Tick]:
        if ticker is not None:
            tick = self._latest.get(ticker.strip().upper())
            return [tick] if tick else []
        return list(self._latest.values())

    def publish(self, ticks: Iterable[Tick]) -> int:
        """Record ticks; returns how many differ from the last known tick."""
        changed = 0
        for tick in ticks:
            old = self._latest.get(tick.ticker)
            if (
                old is not None
                and old.price == tick.price
                and old.change == tick.change
                and old.volume == tick.volume
            ):
                continue
            self._latest[tick.ticker] = tick
            self._dirty[tick.ticker] = tick
            changed += 1
        return changed

    def publish_quotes(self, quotes: Iterable[_QuoteLike]) -> int:
        now = datetime.now(UTC).isoformat()
        ticks = [
            Tick(
                ticker=q.ticker.strip().upper(),
                price=float(q.current_price),
                change=q.change,
                change_percent=q.change_percent,
                volume=q.volume,
                ts=now,
            )
            for q in quotes
            if q.current_price is not None and q.current_price > 0
        ]
        return self.publish(ticks)

    def flush(self) -> int:
        """Send the coalesced dirty ticks to subscribers; returns batch size."""
        if not self._dirty:
            return 0
        batch = list(self._dirty.values())
        self._dirty.clear()
        for sub in list(self._subscriptions):
            sub.offer(batch)
        return len(batch)

    def try_acquire_socket(self, user_key: str, *, per_user: int, total: int) -> bool:
        """Reserve a socket slot; False when the per-user or global cap is hit."""
        if sum(self._user_sockets.values()) >= total:
            return False
        if self._user_sockets.get(user_key, 0) >= per_user:
            return False
        self._user_sockets[user_key] = self._user_sockets.get(user_key, 0) + 1
        return True

    def release_socket(self, user_key: str) -> None:
        left = self._user_sockets.get(user_key, 0) - 1
        if left > 0:
            self._user_sockets[user_key] = left
        else:
            self._user_sockets.pop(user_key, None)

    def subscribe(self, tickers: Iterable[str] | None = None) -> TickSubscription:
        wanted = frozenset(t.strip().upper() for t in tickers if t.strip()) if tickers else None
        sub = TickSubscription(tickers=wanted)
        self._subscriptions.add(sub)
        return sub

    def unsubscribe(self, sub: TickSubscription) -> None:
        self._subscriptions.discard(sub)

    async def _run(self, flush_seconds: float) -> None:
        while True:
            try:
                await asyncio.sleep(flush_seconds)
                self.flush()
            except asyncio.CancelledError:
                break
            except Exception:
                logger.exception("TickHub flush failed")

    def start(self, flush_seconds: float = 1.0) -> None:
        if self._task is None:
            self._task = asyncio.create_task(self._run(max(0.2, flush_seconds)))

    async def stop(self) -> None:
        if self._task is not None:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
            self._task = None


_hub: TickHub | None = None


def get_tick_hub() -> TickHub:
    global _hub
    if _hub is None:
        _hub = TickHub()
    return _hub
