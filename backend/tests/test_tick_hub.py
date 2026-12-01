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


def _keyed(**kw):
    return Settings(
        live_price_source="younit",
        younit_live_enabled=True,
        younit_trading_id="t",
        younit_api_key="k",
        **kw,
    )


def test_build_tick_source_default_is_none_and_needs_key() -> None:
    from app.market_data.younit_ticks import YounitSourceNotReadyError, build_tick_source

    hub = TickHub()
    assert build_tick_source(Settings(), hub) is None
    with pytest.raises(YounitSourceNotReadyError):
        build_tick_source(Settings(live_price_source="younit", younit_live_enabled=True), hub)
    assert build_tick_source(_keyed(), hub) is not None


def test_younit_updates_merge_and_reach_hub() -> None:
    from app.market_data.younit_ticks import build_tick_source

    async def run() -> list[Tick]:
        hub = TickHub()
        source = build_tick_source(_keyed(), hub)
        source._loop = asyncio.get_running_loop()
        sub = hub.subscribe()
        source.apply_update("COMI", {"m_LastTradePrice": "140.5", "m_TradedVolume": "1,000"})
        source.apply_update("COMI", {"m_LastTradePrice": None, "m_Change": "0.5"})  # keeps price
        source.apply_update("ETEL", {"m_LastTradePrice": "0"})  # ignored
        await asyncio.sleep(0.05)
        assert hub.external_fresh()
        hub.flush()
        return sub.queue.get_nowait()

    batch = asyncio.run(run())
    assert len(batch) == 1
    assert batch[0].ticker == "COMI" and batch[0].price == 140.5
    assert batch[0].volume == 1000.0 and batch[0].change == 0.5


def test_session_reuse_and_429_cooldown(tmp_path, monkeypatch: pytest.MonkeyPatch) -> None:
    import sys
    import time
    import types

    class AuthError(Exception):
        def __init__(self, msg: str = "", status_code: int | None = None) -> None:
            super().__init__(msg)
            self.status_code = status_code

    class TokenRecord:
        def __init__(self, value: str, ttl: int, token_type: str) -> None:
            self.value, self.token_type = value, token_type
            self.expires_at = time.monotonic() + ttl

    class IdentityProvider:
        logins = 0
        fail_429 = False

        def _fetch_token(self) -> None:
            IdentityProvider.logins += 1
            if IdentityProvider.fail_429:
                raise AuthError("429", status_code=429)
            self._token = TokenRecord("tok", 3600, "Bearer")

        def handle_401(self) -> str:
            return "refreshed"

    auth = types.SimpleNamespace(
        IdentityProvider=IdentityProvider, AuthError=AuthError, _TokenRecord=TokenRecord
    )
    younit_pkg = types.ModuleType("younit")
    younit_pkg.auth = auth
    monkeypatch.setitem(sys.modules, "younit", younit_pkg)
    monkeypatch.setitem(sys.modules, "younit.auth", auth)
    monkeypatch.setenv("YOUNIT_STATE_DIR", str(tmp_path))
    from app.market_data import younit_session

    monkeypatch.setattr(younit_session, "_installed", False)
    assert younit_session.install()
    IdentityProvider()._fetch_token()
    IdentityProvider()._fetch_token()  # "restart": reuses the saved token
    assert IdentityProvider.logins == 1
    saved = (tmp_path / "younit_session.json").read_text()
    assert "tok" in saved and "key" not in saved
    assert oct((tmp_path / "younit_session.json").stat().st_mode & 0o777) == "0o600"
    provider = IdentityProvider()
    provider.handle_401()
    IdentityProvider.fail_429 = True
    with pytest.raises(AuthError):
        provider._fetch_token()
    logins = IdentityProvider.logins
    with pytest.raises(AuthError):
        IdentityProvider()._fetch_token()  # cooling down: no login request
    assert IdentityProvider.logins == logins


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


def test_socket_caps_per_user_and_total() -> None:
    from app.market_data.tick_hub import TickHub

    hub = TickHub()
    assert hub.try_acquire_socket("a", per_user=2, total=3)
    assert hub.try_acquire_socket("a", per_user=2, total=3)
    assert not hub.try_acquire_socket("a", per_user=2, total=3)
    assert hub.try_acquire_socket("b", per_user=2, total=3)
    assert not hub.try_acquire_socket("c", per_user=2, total=3)
    hub.release_socket("a")
    assert hub.try_acquire_socket("c", per_user=2, total=3)
