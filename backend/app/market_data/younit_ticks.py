"""Younit live-price source for the tick hub (scaffold, OFF by default).

Enabled only when LIVE_PRICE_SOURCE=younit and YOUNIT_LIVE_ENABLED=true, with a
Younit key/secret dedicated to Sahmi in YOUNIT_API_KEY / YOUNIT_API_SECRET
(env or Fly secrets). It must hold exactly ONE upstream connection and feed
TickHub.publish(); TradingView polling stays as the fallback source.

The network part (login, token reuse across restarts, 429 cooldown, price
stream) is intentionally not implemented yet: it needs the real key and the
written go-ahead on Younit/EGX redistribution terms first.
"""

from __future__ import annotations

from app.core.config import Settings
from app.market_data.tick_hub import TickHub


class YounitSourceNotReadyError(RuntimeError):
    """Younit source was requested but is disabled or not configured."""


class YounitTickSource:
    def __init__(self, settings: Settings, hub: TickHub) -> None:
        if not settings.younit_live_enabled:
            raise YounitSourceNotReadyError("Younit live prices are disabled")
        if settings.younit_api_key is None or settings.younit_api_secret is None:
            raise YounitSourceNotReadyError("YOUNIT_API_KEY / YOUNIT_API_SECRET are not set")
        self._hub = hub
        self._key = settings.younit_api_key
        self._secret = settings.younit_api_secret

    async def run(self) -> None:  # pragma: no cover - needs the real key
        raise NotImplementedError("Younit stream wiring is pending the key and terms check")


def build_tick_source(settings: Settings, hub: TickHub) -> YounitTickSource | None:
    """Return the Younit source, or None when TradingView polling is the source."""
    if settings.live_price_source != "younit":
        return None
    return YounitTickSource(settings, hub)
