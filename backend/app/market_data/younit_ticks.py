"""Younit live-price source for the tick hub (OFF by default).

Enabled only with LIVE_PRICE_SOURCE=younit and YOUNIT_LIVE_ENABLED=true, using a
Younit key dedicated to Sahmi (YOUNIT_TRADING_ID / YOUNIT_API_KEY, env or Fly
secrets). One Lightstreamer connection, several multi-item MERGE subscriptions,
read only: this module never places or touches orders.

Ticks go into TickHub.publish() from the SDK thread via the event loop. While
Younit delivers data the TradingView poll stays quiet; if Younit goes stale for
30s the TradingView poll feeds the hub again (see QuoteBroadcaster).

Needs the optional extra: pip install ".[younit]" (younit-sdk, lightstreamer).
Tested here only with fakes; not against the real Younit service.
"""

from __future__ import annotations

import asyncio
import logging
import threading
from datetime import UTC, datetime
from typing import Any

from app.core.config import Settings
from app.market_data.tick_hub import Tick, TickHub

logger = logging.getLogger(__name__)

STOCK_CLASSES = {"LocalSecurity_IN", "LocalSecurity_OUT", "OTC"}
FIELDS = [
    "key",
    "m_SymbolID",
    "m_ShortName",
    "m_LastTradePrice",
    "m_TradedVolume",
    "m_Change",
    "m_PercentChange",
]
# Every connect attempt performs a full gateway login, so reconnects must
# back off hard: a crash-loop at a fixed short interval hammers the shared
# gateway with logins and gets the server IP firewall-blocked.
BACKOFF_RECONNECT = (30, 60, 120, 300)
BACKOFF_429 = (60, 120, 300)


class YounitSourceNotReadyError(RuntimeError):
    """Younit source was requested but is disabled or not configured."""


def _num(value: Any) -> float | None:
    try:
        if value is None or value == "":
            return None
        return float(str(value).replace(",", ""))
    except (TypeError, ValueError):
        return None


class YounitTickSource:
    def __init__(self, settings: Settings, hub: TickHub, chunk_size: int = 100) -> None:
        if not settings.younit_live_enabled:
            raise YounitSourceNotReadyError("Younit live prices are disabled")
        if settings.younit_api_key is None or not settings.younit_trading_id:
            raise YounitSourceNotReadyError("YOUNIT_TRADING_ID / YOUNIT_API_KEY are not set")
        self._hub = hub
        self._trading_id = settings.younit_trading_id
        self._api_key = settings.younit_api_key.get_secret_value()
        self._chunk = max(20, min(chunk_size, 150))
        self._item_to_symbol: dict[str, str] = {}
        self._last: dict[str, dict[str, float | None]] = {}
        self._loop: asyncio.AbstractEventLoop | None = None
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._client: Any = None
        self._streaming: Any = None
        self._subs: list[Any] = []
        self.last_error = ""

    # -- update path (called from the SDK thread) --------------------------
    def apply_update(self, symbol: str, raw: dict[str, Any]) -> None:
        row = self._last.setdefault(symbol, {})
        for key, field in (
            ("price", "m_LastTradePrice"),
            ("volume", "m_TradedVolume"),
            ("change", "m_Change"),
            ("pct", "m_PercentChange"),
        ):
            value = _num(raw.get(field))
            if value is not None:  # MERGE: keep older values for fields not sent
                row[key] = value
        price = row.get("price")
        if not price or price <= 0:
            return
        tick = Tick(
            ticker=symbol,
            price=price,
            change=row.get("change"),
            change_percent=row.get("pct"),
            volume=row.get("volume"),
            ts=datetime.now(UTC).isoformat(),
        )
        loop = self._loop
        if loop is None or loop.is_closed():
            return
        loop.call_soon_threadsafe(self._publish, tick)

    def _publish(self, tick: Tick) -> None:
        self._hub.mark_external()
        self._hub.publish([tick])

    # -- connection (SDK thread) -------------------------------------------
    def _connect_once(self) -> None:  # pragma: no cover - needs the real SDK
        from lightstreamer.client import Subscription
        from younit import Client
        from younit.streaming.parsers import SYMBOL_FIELDS

        from app.market_data import younit_session

        younit_session.install()
        self._client = Client(
            trading_id=self._trading_id,
            api_key=self._api_key,
            timeout_seconds=20,
            lazy_symbols=True,
        )
        items: dict[str, str] = {}
        for stock in self._client.list_stocks(market_id=1) or []:
            cls = str(getattr(stock, "security_class_name", "") or "")
            symbol = str(getattr(stock, "symbol", "") or "").strip().upper()
            stock_id = getattr(stock, "stock_id", None)
            if cls in STOCK_CLASSES and symbol and stock_id is not None:
                items[f"sy{stock_id}"] = symbol
        if not items:
            raise RuntimeError("Younit stock list is empty")
        self._item_to_symbol = items
        streaming = self._client.streaming
        streaming.connect()
        self._streaming = streaming
        names = list(items)
        for i in range(0, len(names), self._chunk):
            chunk = names[i : i + self._chunk]
            sub = Subscription("MERGE", chunk, SYMBOL_FIELDS)
            sub.setDataAdapter("PROXY_MarketBeat")
            sub.setRequestedSnapshot("yes")
            sub.addListener(_Listener(self))
            streaming._ls_client.subscribe(sub)
            self._subs.append(sub)
        logger.info("Younit stream connected: %d stocks", len(items))

    def _disconnect(self) -> None:  # pragma: no cover
        try:
            if self._streaming is not None:
                self._streaming.disconnect()
        except Exception:
            logger.debug("Younit disconnect failed", exc_info=True)
        self._streaming = None
        self._client = None
        self._subs = []

    def _run(self) -> None:  # pragma: no cover - needs the real SDK
        fails = 0
        while not self._stop.is_set():
            try:
                if self._streaming is not None and self._streaming.is_connected():
                    self._stop.wait(5)
                    continue
                self._disconnect()
                self._connect_once()
                fails = 0
            except Exception as exc:
                self.last_error = f"{type(exc).__name__}: {str(exc)[:200]}"
                logger.warning("Younit stream error: %s", self.last_error)
                self._disconnect()
                fails += 1
                text = str(exc).lower()
                rate_limited = "429" in text or "too many" in text
                ladder = BACKOFF_429 if rate_limited else BACKOFF_RECONNECT
                self._stop.wait(ladder[min(fails - 1, len(ladder) - 1)])

    def start(self) -> None:
        if self._thread is not None and self._thread.is_alive():
            return
        self._loop = asyncio.get_running_loop()
        self._stop.clear()
        self._thread = threading.Thread(target=self._run, daemon=True, name="younit-ticks")
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        self._disconnect()


class _Listener:
    """Lightstreamer listener: maps an item update to a symbol tick."""

    def __init__(self, source: YounitTickSource) -> None:
        self._source = source

    def onItemUpdate(self, update: Any) -> None:  # noqa: N802
        try:
            symbol = self._source._item_to_symbol.get(str(update.getItemName() or ""))
            if symbol:
                self._source.apply_update(symbol, {f: update.getValue(f) for f in FIELDS})
        except Exception:
            logger.debug("Younit update failed", exc_info=True)

    def onSubscription(self) -> None:  # noqa: N802
        pass

    def onUnsubscription(self) -> None:  # noqa: N802
        pass

    def onSubscriptionError(self, code: int, message: str) -> None:  # noqa: N802
        self._source.last_error = f"subscription [{code}] {str(message)[:120]}"

    def onListenStart(self) -> None:  # noqa: N802
        pass

    def onListenEnd(self) -> None:  # noqa: N802
        pass


def build_tick_source(settings: Settings, hub: TickHub) -> YounitTickSource | None:
    """Return the Younit source, or None when TradingView polling is the source."""
    if settings.live_price_source != "younit":
        return None
    return YounitTickSource(settings, hub)
