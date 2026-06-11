import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/jarvis_chat_repository.dart';
import '../data/jarvis_session_repository.dart';
import '../data/vision_repository.dart';
import '../../jarvis_voice/data/jarvis_realtime_service.dart';
import '../../jarvis_voice/presentation/providers/voice_session_provider.dart';

// ── Message model ─────────────────────────────────────────────────────────────

enum MessageRole { user, assistant, system }

/// Distinguishes plain text messages from chart-analysis cards.
enum MessageType { text, chartAnalysis }

class ChatMessage {
  final String id;
  final MessageRole role;
  final String content;
  final DateTime timestamp;
  final bool isError;
  final MessageType type;

  /// Non-null when [type] == [MessageType.chartAnalysis].
  final ChartAnalysis? chartAnalysis;

  /// Thumbnail bytes shown in the user bubble when an image was uploaded.
  final String? imageB64Preview; // base64, used only for display

  const ChatMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.timestamp,
    this.isError = false,
    this.type = MessageType.text,
    this.chartAnalysis,
    this.imageB64Preview,
  });

  ChatMessage copyWith({String? content, bool? isError}) => ChatMessage(
        id: id,
        role: role,
        content: content ?? this.content,
        timestamp: timestamp,
        isError: isError ?? this.isError,
        type: type,
        chartAnalysis: chartAnalysis,
        imageB64Preview: imageB64Preview,
      );

  /// Serialize to Firestore. imageB64Preview is intentionally omitted (too large).
  Map<String, dynamic> toFirestoreMap() => {
        'id': id,
        'role': role.name,
        'content': content,
        'timestamp': Timestamp.fromDate(timestamp),
        'is_error': isError,
        'type': type.name,
        if (chartAnalysis != null) 'chart_analysis': chartAnalysis!.toJson(),
      };

  factory ChatMessage.fromFirestoreMap(Map<String, dynamic> m) {
    final roleStr = m['role'] as String? ?? 'assistant';
    final typeStr = m['type'] as String? ?? 'text';
    final ts = m['timestamp'];
    final DateTime dt = ts is Timestamp
        ? ts.toDate()
        : ts is int
            ? DateTime.fromMillisecondsSinceEpoch(ts)
            : DateTime.now();

    ChartAnalysis? analysis;
    if (typeStr == 'chartAnalysis') {
      final raw = m['chart_analysis'];
      if (raw is Map) {
        analysis = ChartAnalysis.fromJson(Map<String, dynamic>.from(raw));
      }
    }

    return ChatMessage(
      id: m['id'] as String? ?? '',
      role: MessageRole.values.firstWhere(
        (r) => r.name == roleStr,
        orElse: () => MessageRole.assistant,
      ),
      content: m['content'] as String? ?? '',
      timestamp: dt,
      isError: m['is_error'] as bool? ?? false,
      type: MessageType.values.firstWhere(
        (t) => t.name == typeStr,
        orElse: () => MessageType.text,
      ),
      chartAnalysis: analysis,
    );
  }
}

// ── State ─────────────────────────────────────────────────────────────────────

class JarvisChatState {
  final List<ChatMessage> messages;
  final bool isTyping;          // Jarvis is generating a response
  final bool isOnline;          // Jarvis service reachable
  final bool isCheckingStatus;
  final String? errorBanner;    // shown at top of chat if non-null
  final String? sessionId;      // current Firestore session ID (null = not yet created)
  final List<JarvisSessionSummary> sessions; // loaded for history sheet
  final bool isLoadingSessions;

  const JarvisChatState({
    this.messages = const [],
    this.isTyping = false,
    this.isOnline = true,
    this.isCheckingStatus = false,
    this.errorBanner,
    this.sessionId,
    this.sessions = const [],
    this.isLoadingSessions = false,
  });

  JarvisChatState copyWith({
    List<ChatMessage>? messages,
    bool? isTyping,
    bool? isOnline,
    bool? isCheckingStatus,
    String? errorBanner,
    bool clearError = false,
    String? sessionId,
    bool clearSession = false,
    List<JarvisSessionSummary>? sessions,
    bool? isLoadingSessions,
  }) =>
      JarvisChatState(
        messages: messages ?? this.messages,
        isTyping: isTyping ?? this.isTyping,
        isOnline: isOnline ?? this.isOnline,
        isCheckingStatus: isCheckingStatus ?? this.isCheckingStatus,
        errorBanner: clearError ? null : (errorBanner ?? this.errorBanner),
        sessionId: clearSession ? null : (sessionId ?? this.sessionId),
        sessions: sessions ?? this.sessions,
        isLoadingSessions: isLoadingSessions ?? this.isLoadingSessions,
      );
}

// ── Notifier ──────────────────────────────────────────────────────────────────

class JarvisChatNotifier extends StateNotifier<JarvisChatState> {
  JarvisChatNotifier(
    this._repo,
    this._visionRepo,
    this._realtime,
    this._sessionRepo,
    this._user,
  ) : super(const JarvisChatState()) {
    _initSession();
    checkStatus();
  }

  final JarvisChatRepository _repo;
  final VisionRepository _visionRepo;
  /// Nullable -- only set when a voice session is active. Used to inject
  /// chart narration so Jarvis speaks the analysis aloud after image upload.
  final JarvisRealtimeService? _realtime;
  final JarvisSessionRepository _sessionRepo;
  final User _user;

  int _msgCounter = 0;
  String _nextId() => 'msg_${++_msgCounter}';

  // -- Session init -----------------------------------------------------------

  /// On startup: load the most recent session from Firestore.
  /// If none exists, show the welcome message (session is created on first send).
  Future<void> _initSession() async {
    final result = await _sessionRepo.loadRecentSession(_user.uid);
    if (!mounted) return;

    if (result != null && result.messages.isNotEmpty) {
      // Restore from last session -- no welcome needed
      state = state.copyWith(
        messages: result.messages,
        sessionId: result.sessionId,
      );
    } else {
      // Fresh start
      _addWelcome();
    }
  }

  /// Ensures a Firestore session doc exists, creating one if needed.
  Future<String> _ensureSession(String firstUserMessage) async {
    if (state.sessionId != null) return state.sessionId!;

    final title = firstUserMessage.length > 50
        ? '${firstUserMessage.substring(0, 47)}...'
        : firstUserMessage;
    final sessionId = await _sessionRepo.createSession(_user.uid, title: title);
    if (mounted) state = state.copyWith(sessionId: sessionId);
    return sessionId;
  }

  /// Persist a completed exchange (user + assistant messages) to Firestore.
  Future<void> _persistExchange(
    ChatMessage userMsg,
    ChatMessage assistantMsg,
    String sessionId, {
    required bool isFirstExchange,
  }) async {
    await _sessionRepo.saveMessages(
      _user.uid,
      sessionId,
      [userMsg, assistantMsg],
      updateTitle: isFirstExchange,
      title: userMsg.content.length > 50
          ? '${userMsg.content.substring(0, 47)}...'
          : userMsg.content,
    );
  }

  // -- Public API -------------------------------------------------------------

  /// Send a user message and await Jarvis's reply.
  Future<void> sendMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || state.isTyping) return;

    // Ensure a Firestore session exists (creates one if needed on first message)
    final isFirstExchange = state.sessionId == null ||
        state.messages.where((m) => m.role == MessageRole.user).isEmpty;
    final sessionId = await _ensureSession(trimmed);

    // Add user bubble immediately
    final userMsg = ChatMessage(
      id: _nextId(),
      role: MessageRole.user,
      content: trimmed,
      timestamp: DateTime.now(),
    );
    state = state.copyWith(
      messages: [...state.messages, userMsg],
      isTyping: true,
      clearError: true,
    );

    // Build history for multi-turn context (last 10 turns max)
    final history = _buildHistory();

    try {
      final reply = await _repo.chat(
        _user,
        message: trimmed,
        history: history,
      );

      final assistantMsg = ChatMessage(
        id: _nextId(),
        role: MessageRole.assistant,
        content: reply,
        timestamp: DateTime.now(),
      );
      state = state.copyWith(
        messages: [...state.messages, assistantMsg],
        isTyping: false,
      );

      // Persist exchange to Firestore (fire-and-forget -- don't block UI)
      _persistExchange(
        userMsg,
        assistantMsg,
        sessionId,
        isFirstExchange: isFirstExchange,
      );
    } on JarvisOfflineException catch (e) {
      state = state.copyWith(
        isTyping: false,
        isOnline: false,
        errorBanner: 'Could not reach the AI backend. Check your connection.',
      );
      _addErrorBubble(e.message);
    } catch (e) {
      state = state.copyWith(
        isTyping: false,
        errorBanner: 'Something went wrong. Try again.',
      );
      _addErrorBubble('Error: $e');
    }
  }

  /// Pick a chart image from the gallery and run vision analysis.
  Future<void> analyseChartImage({String? symbol, String? question}) async {
    if (state.isTyping) return;

    final picked = await _visionRepo.pickImage();
    if (picked == null) return;

    final previewB64 = picked.b64.length > 54000
        ? picked.b64.substring(0, 54000)
        : picked.b64;

    final userMsg = ChatMessage(
      id: _nextId(),
      role: MessageRole.user,
      content: question?.isNotEmpty == true
          ? 'Chart uploaded: "$question"'
          : 'Chart uploaded -- please analyse this.',
      timestamp: DateTime.now(),
      imageB64Preview: previewB64,
    );

    state = state.copyWith(
      messages: [...state.messages, userMsg],
      isTyping: true,
      clearError: true,
    );

    try {
      final analysis = await _visionRepo.analyseChart(
        _user,
        imageB64: picked.b64,
        mediaType: picked.mediaType,
        symbol: symbol,
        question: question,
      );

      final analysisMsg = ChatMessage(
        id: _nextId(),
        role: MessageRole.assistant,
        content: analysis.summary,
        timestamp: DateTime.now(),
        type: MessageType.chartAnalysis,
        chartAnalysis: analysis,
      );

      state = state.copyWith(
        messages: [...state.messages, analysisMsg],
        isTyping: false,
      );

      if (analysis.narration.isNotEmpty) {
        _realtime?.injectNarration(analysis.narration);
      }

      // Persist the chart exchange
      final sessionId = await _ensureSession(userMsg.content);
      _persistExchange(
        userMsg,
        analysisMsg,
        sessionId,
        isFirstExchange: state.messages
            .where((m) => m.role == MessageRole.user)
            .length <= 1,
      );
    } on VisionException catch (e) {
      state = state.copyWith(isTyping: false);
      _addErrorBubble('Chart analysis failed: ${e.message}');
    } catch (e) {
      state = state.copyWith(isTyping: false);
      _addErrorBubble('Unexpected error during chart analysis: $e');
    }
  }

  /// Ping Jarvis to update the online status indicator.
  Future<void> checkStatus() async {
    state = state.copyWith(isCheckingStatus: true);
    final online = await _repo.isOnline(_user);
    state = state.copyWith(
      isOnline: online,
      isCheckingStatus: false,
      errorBanner: online ? null : 'AI backend may be slow -- messages will still be sent',
      clearError: online,
    );
  }

  /// Clear all messages and start a new Firestore session.
  void clearHistory() {
    state = const JarvisChatState();
    _addWelcome();
    checkStatus();
  }

  /// Load the list of past sessions for the history sheet.
  Future<void> loadSessionHistory() async {
    state = state.copyWith(isLoadingSessions: true);
    final sessions = await _sessionRepo.listSessions(_user.uid);
    if (mounted) {
      state = state.copyWith(
        sessions: sessions,
        isLoadingSessions: false,
      );
    }
  }

  /// Switch to a previous session (replaces active messages).
  Future<void> switchSession(String sessionId) async {
    final messages = await _sessionRepo.loadSession(_user.uid, sessionId);
    if (!mounted) return;
    if (messages.isNotEmpty) {
      state = state.copyWith(messages: messages, sessionId: sessionId);
    }
  }

  // -- Private helpers --------------------------------------------------------

  void _addWelcome() {
    state = state.copyWith(
      messages: [
        ChatMessage(
          id: _nextId(),
          role: MessageRole.assistant,
          content:
              "Hey! I'm Jarvis, your AI financial coach.\n\n"
              "I can help you with market data, stock analysis, and general finance questions -- "
              "or just have a conversation.\n\n"
              "Try asking: What's the RSI on AAPL? or Explain what MACD tells me.",
          timestamp: DateTime.now(),
        ),
      ],
    );
  }

  void _addErrorBubble(String text) {
    final errMsg = ChatMessage(
      id: _nextId(),
      role: MessageRole.assistant,
      content: text,
      timestamp: DateTime.now(),
      isError: true,
    );
    state = state.copyWith(messages: [...state.messages, errMsg]);
  }

  /// Convert recent messages to [{role, content}] for the backend history param.
  List<Map<String, dynamic>> _buildHistory() {
    final recent = state.messages
        .where((m) => m.role != MessageRole.system && !m.isError)
        .toList();
    // Keep last 10 turns (5 exchanges) to stay within Ollama context
    final sliced = recent.length > 10 ? recent.sublist(recent.length - 10) : recent;
    return sliced.map((m) => {
      'role': m.role == MessageRole.user ? 'user' : 'assistant',
      'content': m.content,
    }).toList();
  }
}

// -- Providers -----------------------------------------------------------------

final jarvisChatProvider =
    StateNotifierProvider<JarvisChatNotifier, JarvisChatState>((ref) {
  final repo = ref.watch(jarvisChatRepositoryProvider);
  final visionRepo = ref.watch(visionRepositoryProvider);
  final sessionRepo = ref.watch(jarvisSessionRepositoryProvider);
  // Watch the realtime service so narration is injected when a voice session
  // is active. The autoDispose provider stays alive while this notifier lives.
  final realtime = ref.watch(jarvisRealtimeServiceProvider);
  final user = FirebaseAuth.instance.currentUser ??
      (throw Exception('JarvisChatProvider: no authenticated user'));
  return JarvisChatNotifier(repo, visionRepo, realtime, sessionRepo, user);
});
