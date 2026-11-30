"""Regression tests for the resource fixes (Younit login backoff, quote-stream
refresh gating, scheduler boot delay)."""

from __future__ import annotations

import pytest


class TestForceRefreshGating:
    def _broadcaster(self):
        from app.market_data.broadcaster import QuoteBroadcaster

        return QuoteBroadcaster()

    def test_no_subscribers_never_forces(self):
        broadcaster = self._broadcaster()
        assert (
            broadcaster._should_force_refresh(has_subscribers=False, market_open=True)
            is False
        )

    def test_anonymous_audience_does_not_force_when_open(self):
        broadcaster = self._broadcaster()
        broadcaster._active_connections.add(object())  # anonymous socket
        assert (
            broadcaster._should_force_refresh(has_subscribers=True, market_open=True)
            is False
        )

    def test_authenticated_audience_forces_when_open(self):
        broadcaster = self._broadcaster()
        broadcaster._active_connections.add(object())
        broadcaster._authenticated_connections.add(object())
        assert (
            broadcaster._should_force_refresh(has_subscribers=True, market_open=True)
            is True
        )

    def test_closed_market_force_is_capped(self):
        from app.market_data.broadcaster import CLOSED_MARKET_REFRESH_SECONDS

        broadcaster = self._broadcaster()
        broadcaster._authenticated_connections.add(object())
        # First forced fetch when closed is allowed...
        assert (
            broadcaster._should_force_refresh(has_subscribers=True, market_open=False)
            is True
        )
        # ...an immediate second one is not...
        assert (
            broadcaster._should_force_refresh(has_subscribers=True, market_open=False)
            is False
        )
        # ...until the closed-market window has passed.
        broadcaster._last_forced_refresh_at -= CLOSED_MARKET_REFRESH_SECONDS + 1
        assert (
            broadcaster._should_force_refresh(has_subscribers=True, market_open=False)
            is True
        )

    def test_disconnect_drops_authenticated_status(self):
        import asyncio

        from app.market_data.broadcaster import QuoteBroadcaster

        broadcaster = QuoteBroadcaster()
        socket = object()
        broadcaster._active_connections.add(socket)
        broadcaster._authenticated_connections.add(socket)
        asyncio.run(broadcaster.disconnect(socket))  # type: ignore[arg-type]
        assert not broadcaster._active_connections
        assert not broadcaster._authenticated_connections


class TestClosedMarketCacheTtl:
    def test_closed_market_uses_longer_ttl(self, monkeypatch: pytest.MonkeyPatch):
        from types import SimpleNamespace

        from app.market_data import quotes

        settings = SimpleNamespace(market_quotes_refresh_seconds=5.0)
        assert quotes._fresh_ttl_seconds(settings, market_open=True) == 5.0
        assert (
            quotes._fresh_ttl_seconds(settings, market_open=False)
            == quotes.CLOSED_MARKET_CACHE_SECONDS
        )


class TestBootDelay:
    def test_default(self, monkeypatch: pytest.MonkeyPatch):
        from app.jobs import scheduler

        monkeypatch.delenv("DAILY_SCAN_BOOT_DELAY_SECONDS", raising=False)
        assert scheduler._boot_delay_seconds() == 45

    def test_zero_disables(self, monkeypatch: pytest.MonkeyPatch):
        from app.jobs import scheduler

        monkeypatch.setenv("DAILY_SCAN_BOOT_DELAY_SECONDS", "0")
        assert scheduler._boot_delay_seconds() == 0

    def test_invalid_falls_back_to_default(self, monkeypatch: pytest.MonkeyPatch):
        from app.jobs import scheduler

        monkeypatch.setenv("DAILY_SCAN_BOOT_DELAY_SECONDS", "bogus")
        assert scheduler._boot_delay_seconds() == 45

    def test_capped(self, monkeypatch: pytest.MonkeyPatch):
        from app.jobs import scheduler

        monkeypatch.setenv("DAILY_SCAN_BOOT_DELAY_SECONDS", "9999")
        assert scheduler._boot_delay_seconds() == 600


class TestYounitBackoff:
    def test_reconnect_ladder_is_geared_for_logins(self):
        from app.market_data import younit_ticks

        # Every reconnect is a full gateway login: first retry waits at least
        # 30s and the ladder caps at 300s.
        assert younit_ticks.BACKOFF_RECONNECT[0] >= 30
        assert younit_ticks.BACKOFF_RECONNECT[-1] == 300
        assert younit_ticks.BACKOFF_429[0] >= 60
