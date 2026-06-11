# CLAUDE.md

MarketCoach — Flutter financial analysis app. Firebase Auth + Firestore, Python/FastAPI backend, Claude API for AI analysis.
**Platforms**: Android, iOS, macOS, Windows | **Package**: `com.finance.coach`

---

## Dev Commands

```bash
# Flutter
flutter run                                              # run on default device
flutter run -d <device-id>                              # specific device
flutter run --dart-define=BACKEND_URL=http://192.168.X.X:8000  # physical device on LAN
flutter build apk / appbundle / ios                     # release build
flutter test && flutter analyze                         # test + lint
flutter pub get && flutter clean                        # deps / clean

# Backend (Docker — recommended)
cd python-backend && docker-compose up -d               # starts api + ollama + redis + postgres
docker-compose logs -f api                              # tail api logs

# Backend (Windows bare metal)
cd python-backend && run_dev.bat                        # uvicorn direct

# First-time Ollama model pull (run once after docker-compose up)
docker exec market-coach-ollama ollama pull mistral
docker exec market-coach-ollama ollama pull deepseek-r1:14b
docker exec market-coach-ollama ollama pull nomic-embed-text
docker exec market-coach-ollama ollama pull qwen3:4b

# Firestore data
npm run import-lessons                                  # requires serviceAccountKey.json in project root
```

---

## Backend Deployment

The Python backend runs **locally via Docker Compose**. There is no active cloud deployment.

| Mode | URL | How |
|---|---|---|
| Android emulator | `http://10.0.2.2:8000` | Auto-selected in debug |
| iOS simulator / desktop | `http://127.0.0.1:8000` | Auto-selected in debug |
| Physical device (LAN) | `http://192.168.X.X:8000` | `--dart-define=BACKEND_URL=http://...` |
| Custom override (any) | Any URL | `--dart-define=BACKEND_URL=<url>` always wins |

`productionBackendUrl` in `api_config.dart` still references the old Railway URL — **ignore it**. Release builds should pass `BACKEND_URL` explicitly until a new cloud host is configured.

All API keys live in `python-backend/.env` (gitignored). Flutter holds **no secrets** — only `backendBaseUrl`.

---

## Architecture

**Stack**: Flutter + Riverpod | Firebase Auth + Firestore | FastAPI (`python-backend/`) | Claude API + Ollama

```
lib/
├── app/                # MarketCoachApp + RootShell (5-tab nav + voice FAB)
├── config/             # api_config.dart — URL resolution only, no keys
├── core/               # constants/, enums/, extensions/, theme/ (app_colors.dart, app_theme.dart)
├── data/               # FirestoreService, WatchlistRepository
├── features/
│   ├── chart/          # Custom chart system: controllers, painters, widgets, AssetChartScreen
│   ├── jarvis_chat/    # Jarvis chat: repository, provider, screen, widgets
│   ├── jarvis_voice/   # Voice: audio capture/playback, realtime service, session provider
│   └── lesson_engine/  # Interactive guided lessons: engine, painters, step widgets (12 types)
├── models/             # Plain Dart classes with fromMap()/toMap()
├── providers/          # Riverpod providers (24 total)
├── screens/            # One dir per screen
├── services/           # External API clients (20 services)
├── theme/              # app_tokens.dart — full design-token set (AppColors, AppSpacing, AppText, AppRadius)
├── utils/              # auth_helper, backend_http, crypto_helper, market_hours, performance_utils
└── widgets/            # Reusable widgets: chart/, common/, realtime/, ui/
```

**Navigation**: `RootShell` → **5 tabs** (Home | Trade | Coach | Portfolio | Profile).
- **Trade** tab: Markets sub-tab + Paper Trade sub-tab. Feature cards link to Earnings, Screener, Macro Dashboard.
- **Coach** tab: Learn sub-tab + Analyse sub-tab + Ask (Jarvis) sub-tab.
- Detail screens: `Navigator.push()` / `MaterialPageRoute`.
- Floating pill nav (`FloatingBottomNav`) + `FloatingVoiceButton` FAB in `RootShell`.

**State management**:
- Riverpod — data providers (auth, lessons, analysis, candles, watchlist, portfolio, paper trading, memory…)
- `StatefulWidget` — local UI state
- `StreamBuilder` — real-time Firestore in screens

**Theme**: Material 3 dark. Design tokens in `lib/theme/app_tokens.dart`.
- Canvas bg `#07090D` / `#0B0E14` | Surface `#10141C` / `#161B26` / `#1C2330`
- Accent teal `#2DD4BF` | Up `#22C55E` | Down `#EF4444`
- Full token set: `AppColors`, `AppSpacing`, `AppText`, `AppRadius`

---

## Key Data Flows

| Data | Source | Service / Provider |
|---|---|---|
| Lessons | Firestore `lessons/` | `lessonProvider` |
| Auth state | Firebase Auth | `authStateProvider` |
| Candles (crypto) | Binance WS | `BinanceCandleService` |
| Candles (stocks) | Alpha Vantage → Yahoo fallback | `BinanceCandleService` (shared) |
| Quotes | Binance / Yahoo via backend | `QuoteService` |
| AI analysis (simple) | Claude API via backend | `ClaudeAnalysisService` (24h cache) |
| AI analysis (full) | LangGraph pipeline via backend | `AnalystGraphService` |
| CrewAI swarm | 7-agent crew via backend | `BackendService.runCrew()` |
| Fundamentals | yfinance via backend | `BackendService.getFundamentals()` |
| News | Backend + Firestore | `newsProvider` |
| Macro data | FRED API via backend | `BackendService.getMacroSeries()` |
| Watchlist | Firestore `users/{uid}/watchlist/` | `watchlistServiceProvider` |
| Portfolio | Backend + Firestore | `portfolioProvider` |
| Paper trading | Firestore + backend | `paperTradingProvider` |
| Memory timeline | ChromaDB via backend | `memoryProvider` |
| Realtime (order book, money flow, options) | Backend | `realtimeProviders` |
| Probabilistic data | Backend (Monte Carlo + Bayesian + MacroAgent) | `BackendService.getProbabilistic()` |

**Firestore collections**: `lessons`, `learning`, `market_data`, `users`, `signal_logs`, `voice_sessions`, `accuracy_reports`
**User subcollections**: `lesson_progress/{id}`, `bookmarks/{id}`, `watchlist/{symbol}`, `behavior_events/{id}`, `paper_account`, `paper_trades/{id}`, `chat_sessions/{id}/messages/{id}`

---

## API Configuration (`lib/config/api_config.dart`)

```dart
class APIConfig {
  static const String revenueCatApiKey = 'test_kEvPkZEObFbTyiAPzmxOVqbwZeh';
  static const String revenueCatEntitlement = 'pro';
  static const Set<String> adminEmails = {'sandippandey01.sp@gmail.com'};

  // URL resolution (no keys here)
  static const String productionBackendUrl =
      'https://marketcoach-production.up.railway.app';  // ← legacy, not active

  static String get backendBaseUrl {
    const override = String.fromEnvironment('BACKEND_URL', defaultValue: '');
    if (override.isNotEmpty) return override;
    if (kDebugMode) return _localBackendUrl;   // 10.0.2.2 (Android) or 127.0.0.1
    return productionBackendUrl;               // update when new cloud host is set
  }

  static String get backendWsUrl =>
      backendBaseUrl.replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://');
}
```

---

## Auth Flow

`authStateProvider` (StreamProvider<User?>) → null → `LoginScreen` → `RootShell` on success.

`AuthService`: `signUpWithEmail`, `signInWithEmail`, `signInAnonymously`, `linkAnonymousAccount`, `signOut`.

User profile path: `users/{uid}` — fields: `uid`, `email`, `display_name`, `is_anonymous`, `created_at`, `last_seen_at`.

Admin: `sandippandey01.sp@gmail.com` → all Pro features free (bypasses RevenueCat).

Email verification gate: shown post-signup; blocks `RootShell` until Firebase confirms.

---

## Critical Patterns

### Firestore Timestamp — always safe-parse
```dart
static DateTime? _parseDateTime(dynamic value) {
  if (value == null) return null;
  if (value is Timestamp) return value.toDate();
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is String) return DateTime.tryParse(value);
  return null;
}
```
Field name: use `minutes` not `duration_minutes` in lesson schema.

### StreamBuilder in CustomScrollView
Wrap the **entire** `CustomScrollView` with `StreamBuilder`. Never embed `StreamBuilder` inside a slivers list — causes `RenderViewport expected RenderSliver` + GlobalKey conflicts.

### TvChartWidget
Uses `webview_flutter`. Uses `dart:io` for `Platform` — **do not target Flutter Web** with this widget. Timeframe string must be passed so the chart sets `setVisibleLogicalRange` (not `fitContent`) — prevents candles squashing on short intervals.

### Stock vs Crypto Candles
Check `stock.isCrypto` in `_loadData()`. Crypto → Binance WS; Stocks → Alpha Vantage + Yahoo fallback. Default timeframe: crypto `1h`, stocks `1D`.

### Numeric parsing from backend — always safe-cast
```dart
static double _toDouble(dynamic v) =>
    v == null ? 0.0 : double.tryParse(v.toString()) ?? 0.0;
static int _toInt(dynamic v) =>
    v == null ? 0 : (double.tryParse(v.toString()) ?? 0).toInt();
```
Use these in every `fromJson` that touches numeric fields from backend (Binance returns fractional strings).

### Screener response shape — always handle both List and Map
`BackendService._parseScreenerResponse()` handles both `List` and `Map` shapes from the screener endpoint.

### Riverpod Provider Pattern
```dart
// Service
final myProvider = Provider<MyService>((ref) => MyService(ref.watch(depProvider)));

// Async with param
final lessonProvider = FutureProvider.family<T, String>((ref, id) async { … });

// Real-time
final progressProvider = StreamProvider.family<T?, String>((ref, id) { … });
```

### AutomaticKeepAliveClientMixin
Any screen inside a `TabBar` that has expensive state (e.g. `_AnalysisScreenState`) must use `AutomaticKeepAliveClientMixin` + `wantKeepAlive = true` to prevent nav state loss on tab switch.

---

## Working Rules

**Prime directive**: Ship working code in small vertical slices. Do not redesign UI unless explicitly asked.

**Output format**: plan (≤8 bullets) → minimal diff → explanation (≤5 bullets) → how to test. Do NOT paste entire files.

**Architecture**: Respect existing `lib/` structure. Riverpod for new providers, `StatefulWidget` for local UI state. No speculative abstractions.

**Security**: Never hardcode API keys in committed files.

**Done criteria**: builds + no nav crashes + works end-to-end.

---

## AI Engine Status

| Feature | Status |
|---|---|
| CrewAI **7-agent** swarm (Market/Sentiment/Fundamentals/Technical/Risk/Quant/Coach) | ✅ Done |
| LangGraph **evidence pipeline** (intent→user_ctx→evidence_collector→factor_scorer→reasoning→verification→synthesis) | ✅ Done |
| LangGraph **legacy pipeline** (intent→user_ctx→tool_router→reasoning→verification→synthesis) | ✅ Available via `USE_EVIDENCE_PIPELINE=False` |
| FundamentalsAgent — DCF, WACC, margin of safety, earnings quality (DeepSeek-R1:14b) | ✅ Done |
| RiskAgent — ATR stop/TP, 2%-rule position sizing, VaR95, CVaR95, black swan flag | ✅ Done |
| QuantAgent — Monte Carlo GBM (1000 paths), Bayesian posterior, prob_profit | ✅ Done |
| MacroAgent — FRED regime classifier (6 regimes), drift/vol multipliers | ✅ Done |
| Probabilistic report — MC + Bayesian + MacroAgent + Reddit unified synthesis | ✅ Done |
| ChromaDB per-user memory (8 categories) | ✅ Done |
| Ollama / Mistral 7B / DeepSeek-R1:14b / Qwen3:4b | ✅ Done |
| Scenario Card (Bull/Base/Bear) | ✅ Done |
| Dean Agent coaching nudges | ✅ Done |
| Email verification gate | ✅ Done |
| RevenueCat subscription service | ✅ Done |
| Market data endpoints (yfinance + Binance) | ✅ Done |
| Jarvis Voice — voice_ws.py proxy + VoiceOverlayBar + FloatingVoiceButton | ✅ Done |
| Chart Vision — vision.py + vision_analysis_service.py + Flutter image picker | ✅ Done |
| Realtime endpoints: orderbook, moneyflow, marketposition, options | ✅ Done |
| FinBERT wired to SentimentAgent (per-article scoring + VADER fallback) | ✅ Done |
| Reddit PRAW sentiment — wired into ProbabilisticReportService | ✅ Done |
| PostgreSQL + pgvector RAG (LlamaIndex) | ✅ Done |
| Voice workers: session_summary, memory_extraction, behavior_analysis | ✅ Done |
| FRED macro service (7 series) | ✅ Done |
| Redis — session_repo + usage_counter_repo | ✅ Done |
| TradingView Lightweight Charts — TvChartWidget (webview_flutter) | ✅ Done |
| Stock detail overhaul (MooMoo UI, A1–A6) | ✅ Done |
| Crypto detail overhaul (MooMoo UI, B1–B4) | ✅ Done |
| Signal engine (6-component composite score) | ✅ Done |
| Accuracy framework (signal logging → outcome checker → daily snapshot) | ✅ Done |
| Backtest engine (Bulkowski pattern table) | ✅ Done |
| APScheduler (hourly outcome check, minute paper-trade check, daily accuracy snapshot) | ✅ Done |
| Paper P&L Hero card on Home screen | 🔴 Missing — design gap |
| Home ambient radial glow | 🔴 Missing — design gap |
| Stock Detail — Flow tab UI (order flow / money flow panels) | 🔴 Not built |
| IAP purchase callback | 🔴 RevenueCat wired; purchase flow not connected |
| Subscription tier gating (full — all screens) | 🟡 Partial — 5 screens only |
| Dynamic quizzes via Ollama | 🟡 Planned |
| PersonaPlex voice (desktop) | ⏳ Future |

---

## Remaining Work — Priority Order

| # | Item | Effort |
|---|---|---|
| 1 | Wire IAP purchase callback in `subscription_service.dart` | 1d |
| 2 | Full subscription gating across all premium screens | 1d |
| 3 | Paper P&L Hero card on Home screen | 2h |
| 4 | Stock Detail — Flow tab (order book + money flow UI panels) | 1d |
| 5 | Home ambient radial glow (design polish) | 30m |
| 6 | EarningsCalendarScreen subscription gate fix | 30m |
| 7 | Dynamic quizzes via Ollama | 2d |
| 8 | Trade screen — Earnings / Screener / Macro tabs wired in Trade context | 1d |
| 9 | Run `flutter analyze` and triage all warnings | 2h |
| 10 | PersonaPlex voice (desktop) | Future |

---

## Docker Services

`cd python-backend && docker-compose up -d`

| Container | Image | Port | Notes |
|---|---|---|---|
| `python-backend-api-1` | Custom Dockerfile | 8000 | FastAPI + hot reload |
| `market-coach-ollama` | `ollama/ollama:latest` | 11434 | Mistral 7B, DeepSeek-R1:14b, Qwen3:4b, nomic-embed-text |
| `market-coach-redis` | `redis:7-alpine` | 6379 | Voice session state + usage counters (256MB, allkeys-lru) |
| `market-coach-postgres` | `pgvector/pgvector:pg16` | 5432 | LlamaIndex RAG document store |

Named volumes: `market-coach-ollama-models`, `market-coach-chroma`, `market-coach-pgvector`, `market-coach-audio`, `market-coach-redis`

---

## Jarvis Voice Architecture

Flutter → `POST /api/voice/session/create` → ephemeral OpenAI Realtime token → Flutter opens WebSocket to OpenAI Realtime.
Tool calls proxied: `tool_call` event → `POST /api/voice/tools/invoke` → result returned.
End session triggers 3 background workers: session_summary, memory_extraction, behaviour_analysis.

Voice entry point: `FloatingVoiceButton` FAB in `RootShell` (bottom-right, above nav bar).

Key files: `jarvis_realtime_service.dart`, `voice_session_provider.dart`, `voice_coach_screen.dart`, `python-backend/app/routers/voice.py`, `session_bootstrap.py`.

**Known limit**: `TvChartWidget` + voice overlay use `dart:io` — not compatible with Flutter Web (non-issue; web is not a target platform).

---

## Flutter Services (20 total in `lib/services/`)

| Service | Purpose |
|---|---|
| `auth_service` | Firebase Auth: signUp, signIn, anonymous, link, signOut |
| `candle_service` (BinanceCandleService) | OHLCV multi-source: Binance WS + Alpha Vantage + Yahoo |
| `quote_service` | Real-time quotes |
| `technical_analysis_service` | Pure Dart EMA / RSI / MACD |
| `pattern_recognition_service` | Pure Dart chart pattern detection |
| `claude_analysis_service` | Simple Claude analysis with 24h in-memory cache |
| `analysis_cache_service` | Cache store for analysis results |
| `analyst_graph_service` | LangGraph pipeline calls (`POST /api/analyst/query`) |
| `backend_service` | HTTP client for all FastAPI endpoints |
| `market_data_service` | Market data helpers |
| `memory_service` | ChromaDB memory calls via backend |
| `watchlist_service` | Watchlist CRUD (shared_preferences) |
| `portfolio_service` | Portfolio aggregation via backend |
| `paper_trading_service` | Paper trading: Firestore + backend |
| `paper_trade_calculator` | P&L calculation helpers |
| `chat_service` | Chat sessions with Jarvis (Firestore + backend) |
| `jarvis_service` | Voice coaching via backend |
| `notification_service` | FCM + local notifications |
| `subscription_service` | RevenueCat subscription management |
| `usage_analytics_service` | Usage event tracking |

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
