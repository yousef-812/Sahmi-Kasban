from __future__ import annotations

from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, Field, field_validator


class MarketInstrumentResponse(BaseModel):
    ticker: str
    provider_symbol: str
    exchange: str
    description: str = ""


class StockSignatureResponse(BaseModel):
    ticker: str
    updated_at: str
    overall_quality_score: float
    approved_by_critic: bool
    critic_confidence: float
    critic_summary: str
    dominant_cycle_sessions: int
    cycle_stability_score: float
    avg_sweep_depth_pct: float
    bounce_probability_pct: float
    fvg_fill_preference_pct: float


class MarketInstrumentListResponse(BaseModel):
    source: str = "legacy_seed_registry"
    total_registry_size: int
    items: list[MarketInstrumentResponse]


class StockAnalysisRequest(BaseModel):
    language: Literal["ar", "en"] = "ar"


class StockAnalysisResponse(BaseModel):
    analysis_id: UUID
    ticker: str
    cached: bool
    market_snapshot_cached: bool
    charged_points: int = Field(ge=0)
    charged_coins: str
    balance_points: int = Field(ge=0)
    balance_coins: str
    data_as_of: datetime
    payload: dict
    sector_momentum_pct: float | None = None
    sector_name: str | None = None
    adaptive_atr_multiple: float | None = None
    market_regime_context: str | None = None
    vwap_20: float | None = None
    sector_quality: dict | None = None


class StockComparisonRequest(BaseModel):
    request_key: str = Field(min_length=12, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")
    tickers: list[str] = Field(min_length=2, max_length=5)
    language: Literal["ar", "en"] = "ar"

    @field_validator("tickers")
    @classmethod
    def normalize_tickers(cls, value: list[str]) -> list[str]:
        normalized = [ticker.strip().upper() for ticker in value if ticker.strip()]
        if len(set(normalized)) != len(normalized):
            raise ValueError("Choose different stock symbols")
        return normalized


class StockComparisonItemResponse(BaseModel):
    rank: int = Field(ge=1, le=5)
    ticker: str
    analysis_id: UUID
    data_as_of: datetime
    signal: str
    final_score: float = Field(ge=0, le=100)
    confidence: float = Field(ge=0, le=100)
    comparison_score: float = Field(ge=0, le=100)
    trend: str
    rsi: float
    average_volume_20: float = Field(ge=0)
    risk_level: str
    risk_score: float = Field(ge=0, le=100)
    entry: float = Field(ge=0)
    stop_loss: float = Field(ge=0)
    target_1: float = Field(ge=0)
    target_2: float = Field(ge=0)
    reward_risk_1: float = Field(ge=0)


class StockComparisonFailureResponse(BaseModel):
    ticker: str
    code: str
    message: str
    retryable: bool = True


class StockComparisonResponse(BaseModel):
    comparison_id: UUID
    request_key: str
    tickers: list[str]
    best_ticker: str
    summary: str
    items: list[StockComparisonItemResponse]
    failed_items: list[StockComparisonFailureResponse] = Field(default_factory=list)
    included_allowance: bool
    comparison_charged_points: int = Field(ge=0)
    comparison_charged_coins: str
    analysis_charged_points: int = Field(ge=0)
    analysis_charged_coins: str
    allowance_used: int = Field(ge=0)
    allowance_remaining: int = Field(ge=0)
    idempotent: bool
    balance_points: int = Field(ge=0)
    balance_coins: str
    disclaimer: str


class MarketQuoteResponse(BaseModel):
    ticker: str
    description: str = ""
    exchange: str = "EGX"
    sector: str | None = None
    current_price: float | None = None
    open_price: float | None = None
    previous_close: float | None = None
    session_high: float | None = None
    session_low: float | None = None
    change: float | None = None
    change_percent: float | None = None
    volume: float | None = None
    week52_high: float | None = None
    week52_low: float | None = None
    market_open: bool = False
    session_change_percent: float | None = None
    session_date: str | None = None
    next_session_open: datetime | None = None


class MarketQuotesResponse(BaseModel):
    source: str
    generated_at: datetime
    market_open: bool
    next_session_open: datetime | None = None
    items: list[MarketQuoteResponse]


class MarketIndicesResponse(BaseModel):
    generated_at: datetime
    market_open: bool
    items: list[MarketQuoteResponse]


class StockInvestmentAnalysisResponse(BaseModel):
    ticker: str
    company_name: str
    sector: str
    current_price: float
    investment_score: float
    pe_ratio: float | None = None
    pb_ratio: float | None = None
    dividend_yield_pct: float | None = None
    roe_pct: float | None = None
    fair_value: float | None = None
    margin_of_safety_pct: float | None = None
    investment_category: str
    market_cap: float | None = None
    eps: float | None = None
    net_income: float | None = None
    total_debt: float | None = None
    valuation_status: str | None = None
    recommendation: str | None = None
    expected_target_price: float | None = None
    expected_timeframe: str | None = None
    expected_return_pct: float | None = None
    strengths: list[str] = Field(default_factory=list)
    risks: list[str] = Field(default_factory=list)


class StockInvestmentComparisonRequest(BaseModel):
    tickers: list[str] = Field(min_length=2, max_length=5)

    @field_validator("tickers")
    @classmethod
    def normalize_tickers(cls, value: list[str]) -> list[str]:
        normalized = [ticker.strip().upper() for ticker in value if ticker.strip()]
        if len(set(normalized)) != len(normalized):
            raise ValueError("اختر رموز أسهم مختلفة للمقارنة")
        return normalized


class StockInvestmentComparisonResponse(BaseModel):
    items: list[StockInvestmentAnalysisResponse]
    best_ticker: str
    summary: str


class SessionReplayCandle(BaseModel):
    timestamp: datetime
    open: float
    high: float
    low: float
    close: float
    volume: float = 0


class SessionReplayResponse(BaseModel):
    ticker: str
    session_date: str
    interval: str
    candles: list[SessionReplayCandle]


class ChartCandle(BaseModel):
    time: int  # unix seconds (UTC)
    open: float
    high: float
    low: float
    close: float
    volume: float = 0


class ChartCandlesResponse(BaseModel):
    ticker: str
    interval: str
    candles: list[ChartCandle]


class StockFlowResponse(BaseModel):
    """ضغط الشراء/البيع المقدّر من OHLCV (CLV×الحجم) — تقدير لا أوامر فعلية."""

    available: bool
    ticker: str
    buy_share_pct: float | None = None
    sell_share_pct: float | None = None
    buy_volume: float | None = None
    sell_volume: float | None = None
    net_volume: float | None = None
    ad_trend: int = 0
    mfi14: float | None = None
    obv_trend: int = 0
    verdict: str = "neutral"
    window_days: int = 0
    as_of: datetime | None = None
    reason: str | None = None


class VolumeProfileBin(BaseModel):
    price_low: float
    price_high: float
    volume: float


class StockVolumeProfileResponse(BaseModel):
    """حجم السعر (POC/منطقة القيمة) من OHLCV — تقريب يومي لا بيانات intrabar."""

    available: bool
    ticker: str
    poc: float | None = None
    value_area_high: float | None = None
    value_area_low: float | None = None
    bins: list[VolumeProfileBin] = Field(default_factory=list)
    above_value_pct: float | None = None
    below_value_pct: float | None = None
    window_days: int = 0
    as_of: datetime | None = None
    reason: str | None = None


class SectorPerformance(BaseModel):
    sector: str
    avg_change_pct: float
    symbols: int


class MarketBreadthResponse(BaseModel):
    """اتساع السوق: صاعد/هابط/ثابت + نسبة AD + أداء قطاعي."""

    available: bool
    advancers: int = 0
    decliners: int = 0
    unchanged: int = 0
    total: int = 0
    advance_decline_ratio: float | None = None
    sector_performance: list[SectorPerformance] = Field(default_factory=list)
    as_of: datetime | None = None
    reason: str | None = None
