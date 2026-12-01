from __future__ import annotations

from datetime import time as datetime_time
from enum import StrEnum
from functools import lru_cache

from pydantic import SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Environment(StrEnum):
    DEVELOPMENT = "development"
    STAGING = "staging"
    PRODUCTION = "production"
    TEST = "test"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    app_name: str = "Sahmi Kasban API"
    app_env: Environment = Environment.DEVELOPMENT
    debug: bool = True
    api_v1_prefix: str = "/api/v1"
    secret_key: str = "development-only-key"
    cors_origins: str = ""
    app_public_url: str = "http://localhost:8000"

    log_level: str = "INFO"
    log_json: bool = True
    sentry_dsn: str = ""
    sentry_release: str = ""
    sentry_traces_sample_rate: float = 0.0
    request_slow_threshold_ms: int = 1_500
    quality_error_rate_alert_percent: float = 5.0
    quality_p95_latency_alert_ms: int = 1_000
    quality_min_request_count: int = 20
    quality_provider_stale_minutes: int = 60

    database_url: str = "sqlite+pysqlite:///./sahmi_kasban_dev.db"
    migration_database_url: str = ""
    database_pool_size: int = 20
    database_max_overflow: int = 30

    access_token_minutes: int = 43_200
    refresh_token_days: int = 30
    email_verification_hours: int = 24
    password_reset_minutes: int = 30
    jwt_algorithm: str = "HS256"
    google_client_id: str = ""

    smtp_host: str = ""
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from_email: str = "noreply@bdaey.com"
    smtp_use_tls: bool = True

    market_data_primary: str = "tradingview"
    market_data_fallback: str = "yfinance"
    market_timezone: str = "Africa/Cairo"
    market_data_period: str = "1y"
    market_data_interval: str = "1d"
    market_data_cache_minutes: int = 720
    market_data_timeout_seconds: float = 20.0
    market_data_min_candles: int = 200
    market_data_depth_provider: str = "none"

    tradingview_websocket_url: str = "wss://data.tradingview.com/socket.io/websocket"
    tradingview_scanner_url: str = "https://scanner.tradingview.com/egypt/scan"
    tradingview_origin: str = "https://www.tradingview.com"
    tradingview_user_agent: str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36"
    tradingview_auth_token: str = "unauthorized_user_token"
    market_instrument_catalog_refresh_hours: int = 12
    market_instrument_catalog_retry_minutes: int = 10
    market_instrument_catalog_timeout_seconds: float = 8.0
    market_instrument_catalog_max_symbols: int = 1_000

    market_quotes_refresh_seconds: float = 5.0
    # Live price source for the tick hub. "tradingview" is the default; "younit"
    # is only honoured when younit_live_enabled is true (OFF until Younit's
    # redistribution terms are cleared and a key is configured).
    live_price_source: str = "tradingview"
    younit_live_enabled: bool = False
    # Separate Younit credentials for Sahmi (never the trading bot's key).
    # Read from env / Fly secrets only; never logged or committed.
    younit_trading_id: str | None = None
    younit_api_key: SecretStr | None = None
    younit_api_secret: SecretStr | None = None
    live_tick_flush_seconds: float = 1.0
    # Caps for /market/ticks/stream sockets (protects the 1 vCPU machine).
    live_ws_max_total: int = 400
    live_ws_max_per_user: int = 3
    # Live chart beta: admins (ADMIN_EMAILS) only, unless this is true.
    live_chart_beta_all: bool = False
    # Paid live prices: when true (and beta_all is true) non-admins need a daily
    # coin pass. Default off so deploying this changes nothing.
    live_chart_paid: bool = False
    live_pass_cost_points: int = 100  # 1 coin per Cairo day
    egx_session_open_time: str = "10:00"
    egx_session_close_time: str = "14:30"
    egx_session_reset_before_minutes: int = 30

    analysis_cost_points: int = 50
    analysis_default_capital: float = 150_000.0
    analysis_risk_per_trade: float = 0.01
    analysis_max_position_value: float = 40_000.0
    analysis_engine_version: str = "core-v2.5"
    analysis_price_reuse_tolerance_pct: float = 0.5
    analysis_enable_fundamentals: bool = False

    historical_replay_provider_concurrency: int = 5
    historical_replay_cpu_concurrency: int = 2
    historical_replay_cache_hours: int = 24
    historical_replay_prepared_cache_entries: int = 320
    historical_replay_active_poll_seconds: float = 0.5
    historical_replay_idle_poll_seconds: float = 5.0

    egx_holidays: str = ""
    investment_scan_hour: int = 14
    investment_scan_minute: int = 45
    stock_report_scan_hour: int = 16
    stock_report_scan_minute: int = 0
    daily_scan_hour: int = 15
    daily_scan_minute: int = 0
    daily_scan_max_concurrency: int = 4
    daily_scan_min_average_turnover_egp: float = 1_000_000.0
    daily_scan_min_nonzero_volume_ratio: float = 0.80
    daily_report_size: int = 10
    daily_report_cost_points: int = 100
    scanner_refresh_enabled: bool = True
    scanner_refresh_minutes: int = 15
    signal_evaluation_enabled: bool = True
    signal_evaluation_minutes: int = 5

    google_play_package_name: str = "com.sahmikasban.sahmi_kasban_mobile"
    google_play_verification_mode: str = "disabled"
    google_play_service_account_json: str = ""
    billing_token_encryption_key: str = ""

    admob_ssv_verification_mode: str = "disabled"
    admob_ssv_keys_url: str = "https://www.gstatic.com/admob/reward/verifier-keys.json"
    admob_android_rewarded_ad_unit_id: str = "ca-app-pub-4624889874966809/2344905348"
    admob_ios_rewarded_ad_unit_id: str = "ca-app-pub-3940256099942544/1712485313"
    admob_android_rewarded_interstitial_ad_unit_id: str = "ca-app-pub-4624889874966809/7604970887"
    admob_ios_rewarded_interstitial_ad_unit_id: str = "ca-app-pub-3940256099942544/6978759866"
    admob_reward_item: str = "coins"
    ad_reward_points: int = 75
    ad_reward_points_rewarded_interstitial: int = 30
    ad_reward_daily_limit: int = 4
    ad_reward_cooldown_seconds: int = 900
    ad_reward_session_minutes: int = 15
    admob_ssv_max_callback_age_seconds: int = 3_600

    @model_validator(mode="after")
    def validate_sensitive_settings(self) -> Settings:
        if self.app_env in {Environment.STAGING, Environment.PRODUCTION}:
            if len(self.secret_key.strip()) < 32:
                raise ValueError("SECRET_KEY must contain at least 32 characters outside development")
            if not self.database_url.startswith("postgresql"):
                raise ValueError("PostgreSQL is required outside development and test environments")

        if self.app_env is Environment.PRODUCTION:
            if not self.smtp_host:
                raise ValueError("SMTP_HOST is required outside development and test environments")
            if self.google_play_verification_mode != "live":
                raise ValueError("Google Play verification must use live mode in production")
            if not self.google_play_service_account_json.strip():
                raise ValueError("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON is required in production")
            if not self.billing_token_encryption_key.strip():
                raise ValueError("BILLING_TOKEN_ENCRYPTION_KEY is required in production")
            if self.admob_ssv_verification_mode != "live":
                raise ValueError("AdMob SSV verification must use live mode in production")
            if "3940256099942544" in self.admob_android_rewarded_ad_unit_id:
                raise ValueError("Replace the Android AdMob test ad unit in production")

        self.log_level = self.log_level.strip().upper()
        if self.log_level not in {"DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"}:
            raise ValueError("LOG_LEVEL must be DEBUG, INFO, WARNING, ERROR, or CRITICAL")
        if not 0 <= self.sentry_traces_sample_rate <= 1:
            raise ValueError("SENTRY_TRACES_SAMPLE_RATE must be between 0 and 1")
        if not 100 <= self.request_slow_threshold_ms <= 120_000:
            raise ValueError("REQUEST_SLOW_THRESHOLD_MS must be between 100 and 120000")
        if not 0 < self.quality_error_rate_alert_percent <= 100:
            raise ValueError("QUALITY_ERROR_RATE_ALERT_PERCENT must be between 0 and 100")
        if not 100 <= self.quality_p95_latency_alert_ms <= 120_000:
            raise ValueError("QUALITY_P95_LATENCY_ALERT_MS must be between 100 and 120000")
        if not 1 <= self.quality_min_request_count <= 100_000:
            raise ValueError("QUALITY_MIN_REQUEST_COUNT must be between 1 and 100000")
        if not 1 <= self.quality_provider_stale_minutes <= 10_080:
            raise ValueError("QUALITY_PROVIDER_STALE_MINUTES must be between 1 and 10080")
        if self.market_data_cache_minutes <= 0:
            raise ValueError("MARKET_DATA_CACHE_MINUTES must be positive")
        if self.market_data_timeout_seconds <= 0:
            raise ValueError("MARKET_DATA_TIMEOUT_SECONDS must be positive")
        if self.market_data_min_candles < 60:
            raise ValueError("MARKET_DATA_MIN_CANDLES must be at least 60")
        if self.market_data_depth_provider.strip().lower() not in {"none", "tradingview"}:
            raise ValueError("MARKET_DATA_DEPTH_PROVIDER must be one of: none, tradingview")
        if not self.tradingview_websocket_url.startswith("wss://"):
            raise ValueError("TRADINGVIEW_WEBSOCKET_URL must use wss://")
        if not self.tradingview_scanner_url.startswith("https://"):
            raise ValueError("TRADINGVIEW_SCANNER_URL must use https://")
        if not self.tradingview_origin.startswith("https://"):
            raise ValueError("TRADINGVIEW_ORIGIN must use https://")
        if not self.tradingview_auth_token.strip():
            raise ValueError("TRADINGVIEW_AUTH_TOKEN must not be empty")
        if not 1 <= self.market_instrument_catalog_refresh_hours <= 168:
            raise ValueError("MARKET_INSTRUMENT_CATALOG_REFRESH_HOURS must be 1..168")
        if not 1 <= self.market_instrument_catalog_retry_minutes <= 1440:
            raise ValueError("MARKET_INSTRUMENT_CATALOG_RETRY_MINUTES must be 1..1440")
        if not 1 <= self.market_instrument_catalog_timeout_seconds <= 60:
            raise ValueError("MARKET_INSTRUMENT_CATALOG_TIMEOUT_SECONDS must be 1..60")
        if not 100 <= self.market_instrument_catalog_max_symbols <= 5_000:
            raise ValueError("MARKET_INSTRUMENT_CATALOG_MAX_SYMBOLS must be 100..5000")
        if not 5 <= self.market_quotes_refresh_seconds <= 600:
            raise ValueError("MARKET_QUOTES_REFRESH_SECONDS must be 5..600")
        if self.live_price_source not in {"tradingview", "younit"}:
            raise ValueError("LIVE_PRICE_SOURCE must be tradingview or younit")
        if self.live_price_source == "younit" and not self.younit_live_enabled:
            raise ValueError("LIVE_PRICE_SOURCE=younit requires YOUNIT_LIVE_ENABLED=true")
        if not 0.2 <= self.live_tick_flush_seconds <= 10:
            raise ValueError("LIVE_TICK_FLUSH_SECONDS must be 0.2..10")
        if not 0 <= self.egx_session_reset_before_minutes <= 240:
            raise ValueError("EGX_SESSION_RESET_BEFORE_MINUTES must be 0..240")
        for session_time in (self.egx_session_open_time, self.egx_session_close_time):
            try:
                datetime_time.fromisoformat(session_time)
            except ValueError:
                raise ValueError("EGX_SESSION_OPEN_TIME/EGX_SESSION_CLOSE_TIME must be HH:MM") from None
        if self.analysis_cost_points <= 0:
            raise ValueError("ANALYSIS_COST_POINTS must be positive")
        if self.analysis_default_capital <= 0:
            raise ValueError("ANALYSIS_DEFAULT_CAPITAL must be positive")
        if not 0 < self.analysis_risk_per_trade <= 0.10:
            raise ValueError("ANALYSIS_RISK_PER_TRADE must be between 0 and 0.10")
        if self.analysis_max_position_value <= 0:
            raise ValueError("ANALYSIS_MAX_POSITION_VALUE must be positive")
        if not 0.05 <= self.analysis_price_reuse_tolerance_pct <= 20:
            raise ValueError("ANALYSIS_PRICE_REUSE_TOLERANCE_PCT must be 0.05..20")
        if not 1 <= self.historical_replay_provider_concurrency <= 10:
            raise ValueError("HISTORICAL_REPLAY_PROVIDER_CONCURRENCY must be 1..10")
        if not 1 <= self.historical_replay_cpu_concurrency <= 8:
            raise ValueError("HISTORICAL_REPLAY_CPU_CONCURRENCY must be 1..8")
        if not 1 <= self.historical_replay_cache_hours <= 168:
            raise ValueError("HISTORICAL_REPLAY_CACHE_HOURS must be 1..168")
        if not 16 <= self.historical_replay_prepared_cache_entries <= 1_000:
            raise ValueError("HISTORICAL_REPLAY_PREPARED_CACHE_ENTRIES must be 16..1000")
        if not 0.1 <= self.historical_replay_active_poll_seconds <= 30:
            raise ValueError("HISTORICAL_REPLAY_ACTIVE_POLL_SECONDS must be 0.1..30")
        if not 1 <= self.historical_replay_idle_poll_seconds <= 300:
            raise ValueError("HISTORICAL_REPLAY_IDLE_POLL_SECONDS must be 1..300")
        if not 0 <= self.daily_scan_hour <= 23:
            raise ValueError("DAILY_SCAN_HOUR must be between 0 and 23")
        if not 0 <= self.daily_scan_minute <= 59:
            raise ValueError("DAILY_SCAN_MINUTE must be between 0 and 59")
        if not 0 <= self.stock_report_scan_hour <= 23:
            raise ValueError("STOCK_REPORT_SCAN_HOUR must be between 0 and 23")
        if not 0 <= self.stock_report_scan_minute <= 59:
            raise ValueError("STOCK_REPORT_SCAN_MINUTE must be between 0 and 59")
        if not 1 <= self.daily_scan_max_concurrency <= 20:
            raise ValueError("DAILY_SCAN_MAX_CONCURRENCY must be between 1 and 20")
        if self.daily_scan_min_average_turnover_egp < 0:
            raise ValueError("DAILY_SCAN_MIN_AVERAGE_TURNOVER_EGP cannot be negative")
        if not 0 <= self.daily_scan_min_nonzero_volume_ratio <= 1:
            raise ValueError("DAILY_SCAN_MIN_NONZERO_VOLUME_RATIO must be between 0 and 1")
        if not 1 <= self.daily_report_size <= 10:
            raise ValueError("DAILY_REPORT_SIZE must be between 1 and 10")
        if self.daily_report_cost_points <= 0:
            raise ValueError("DAILY_REPORT_COST_POINTS must be positive")
        if not 1 <= self.scanner_refresh_minutes <= 1440:
            raise ValueError("SCANNER_REFRESH_MINUTES must be between 1 and 1440")
        if not 1 <= self.signal_evaluation_minutes <= 1440:
            raise ValueError("SIGNAL_EVALUATION_MINUTES must be between 1 and 1440")
        if self.google_play_verification_mode not in {"disabled", "stub", "live"}:
            raise ValueError("GOOGLE_PLAY_VERIFICATION_MODE must be disabled, stub, or live")
        if self.admob_ssv_verification_mode not in {"disabled", "stub", "live"}:
            raise ValueError("ADMOB_SSV_VERIFICATION_MODE must be disabled, stub, or live")
        if not self.google_play_package_name.strip():
            raise ValueError("GOOGLE_PLAY_PACKAGE_NAME must not be empty")
        if not self.admob_ssv_keys_url.startswith("https://"):
            raise ValueError("ADMOB_SSV_KEYS_URL must use https://")
        if self.ad_reward_points <= 0:
            raise ValueError("AD_REWARD_POINTS must be positive")
        if self.ad_reward_points_rewarded_interstitial <= 0:
            raise ValueError("AD_REWARD_POINTS_REWARDED_INTERSTITIAL must be positive")
        if not 1 <= self.ad_reward_daily_limit <= 20:
            raise ValueError("AD_REWARD_DAILY_LIMIT must be between 1 and 20")
        if self.ad_reward_cooldown_seconds < 0:
            raise ValueError("AD_REWARD_COOLDOWN_SECONDS cannot be negative")
        if not 1 <= self.ad_reward_session_minutes <= 60:
            raise ValueError("AD_REWARD_SESSION_MINUTES must be between 1 and 60")
        if not 60 <= self.admob_ssv_max_callback_age_seconds <= 86_400:
            raise ValueError("ADMOB_SSV_MAX_CALLBACK_AGE_SECONDS must be between 60 and 86400")
        return self

    @property
    def cors_origin_list(self) -> tuple[str, ...]:
        return tuple(item.strip() for item in self.cors_origins.split(",") if item.strip())

    @property
    def effective_migration_database_url(self) -> str:
        return self.migration_database_url.strip() or self.database_url

    @property
    def is_production(self) -> bool:
        return self.app_env is Environment.PRODUCTION

    @property
    def sentry_enabled(self) -> bool:
        return bool(self.sentry_dsn.strip())


@lru_cache
def get_settings() -> Settings:
    return Settings()
