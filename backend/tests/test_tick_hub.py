"""Tick hub: coalescing, filtering, slow-subscriber safety, flag guard."""

from __future__ import annotations

import asyncio
from dataclasses import dataclass

import pytest
from pydantic import ValidationError

from app.core.config import Settings
from app.market_data.tick_hub import TICK_QUEUE_MAXSIZE, Tick, TickHub


@dataclass
class Q:
    ticker: str
    current_price: float | None
    change: float | None = 0.0
    change_percent: float | None = 0.0
    volume: float | None = 1.0


def test_coalesces_to_latest_and_skips_unchanged() -> None:
    hub = TickHub()
    sub = hub.subscribe()
    assert hub.publish_quotes([Q("COMI", 100.0), Q("ETEL", 50.0)]) == 2
    assert hub.publish_quotes([Q("COMI", 101.0), Q("COMI", 102.0)]) == 2
    assert hub.publish_quotes([Q("ETEL", 50.0)]) == 0
    assert hub.flush() == 2
    batch = sub.queue.get_nowait()
    assert {t.ticker: t.price for t in batch} == {"COMI": 102.0, "ETEL": 50.0}
    assert hub.flush() == 0


def test_ignores_missing_or_nonpositive_price() -> None:
    hub = TickHub()
    assert hub.publish_quotes([Q("COMI", None), Q("ETEL", 0.0)]) == 0
    assert hub.latest() == []


def test_subscriber_filter_and_latest() -> None:
    hub = TickHub()
    sub = hub.subscribe(["comi"])
    hub.publish_quotes([Q("COMI", 1.0), Q("ETEL", 2.0)])
    hub.flush()
    assert [t.ticker for t in sub.queue.get_nowait()] == ["COMI"]
    assert [t.ticker for t in hub.latest("etel")] == ["ETEL"]
    hub.unsubscribe(sub)
    assert hub.subscriber_count == 0


def test_slow_subscriber_drops_oldest_never_blocks() -> None:
    hub = TickHub()
    sub = hub.subscribe()
    for i in range(TICK_QUEUE_MAXSIZE + 10):
        hub.publish([Tick("COMI", float(i + 1), None, None, None, "t")])
        hub.flush()
    assert sub.queue.qsize() == TICK_QUEUE_MAXSIZE
    last = None
    while not sub.queue.empty():
        last = sub.queue.get_nowait()
    assert last is not None and last[0].price == float(TICK_QUEUE_MAXSIZE + 10)


def test_background_flush_loop_delivers() -> None:
    async def run() -> float:
        hub = TickHub()
        sub = hub.subscribe()
        hub.start(0.2)
        hub.publish_quotes([Q("COMI", 7.0)])
        batch = await asyncio.wait_for(sub.queue.get(), 2)
        await hub.stop()
        return batch[0].price

    assert asyncio.run(run()) == 7.0


def test_younit_source_requires_flag() -> None:
    with pytest.raises((ValidationError, ValueError)):
        Settings(live_price_source="younit", younit_live_enabled=False)
    with pytest.raises((ValidationError, ValueError)):
        Settings(live_price_source="bogus")
    assert Settings().live_price_source == "tradingview"
    assert Settings().younit_live_enabled is False


def test_build_tick_source_default_is_none_and_needs_key() -> None:
    from app.market_data.younit_ticks import YounitSourceNotReadyError, build_tick_source

    hub = TickHub()
    assert build_tick_source(Settings(), hub) is None
    enabled = Settings(live_price_source="younit", younit_live_enabled=True)
    with pytest.raises(YounitSourceNotReadyError):
        build_tick_source(enabled, hub)
    keyed = Settings(
        live_price_source="younit",
        younit_live_enabled=True,
        younit_api_key="k",
        younit_api_secret="s",
    )
    assert build_tick_source(keyed, hub) is not None


def test_live_chart_gate_admin_only_by_default(monkeypatch: pytest.MonkeyPatch) -> None:
    from types import SimpleNamespace

    from app.api.routes.market import live_chart_allowed
    from app.core.config import get_settings

    monkeypatch.setenv("ADMIN_EMAILS", "boss@example.com")
    get_settings.cache_clear()
    try:
        assert live_chart_allowed(SimpleNamespace(email="Boss@example.com"))
        assert not live_chart_allowed(SimpleNamespace(email="user@example.com"))
        monkeypatch.setenv("LIVE_CHART_BETA_ALL", "true")
        get_settings.cache_clear()
        assert live_chart_allowed(SimpleNamespace(email="user@example.com"))
    finally:
        get_settings.cache_clear()
