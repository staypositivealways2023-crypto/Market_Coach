import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/jarvis_chat_provider.dart';

// ── Session summary model ─────────────────────────────────────────────────────

class JarvisSessionSummary {
  final String sessionId;
  final String title;
  final DateTime createdAt;
  final DateTime lastMessageAt;
  final int messageCount;

  const JarvisSessionSummary({
    required this.sessionId,
    required this.title,
    required this.createdAt,
    required this.lastMessageAt,
    required this.messageCount,
  });

  factory JarvisSessionSummary.fromDoc(DocumentSnapshot doc) {
    final d = doc.data() as Map<String, dynamic>? ?? {};
    return JarvisSessionSummary(
      sessionId: doc.id,
      title: d['title'] as String? ?? 'Conversation',
      createdAt: _parseTs(d['created_at']) ?? DateTime.now(),
      lastMessageAt: _parseTs(d['last_message_at']) ?? DateTime.now(),
      messageCount: d['message_count'] as int? ?? 0,
    );
  }

  static DateTime? _parseTs(dynamic v) {
    if (v == null) return null;
    if (v is Timestamp) return v.toDate();
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    return null;
  }
}

// ── Repository ────────────────────────────────────────────────────────────────

/// Manages Jarvis chat session persistence in Firestore.
///
/// Firestore layout:
///   users/{uid}/chat_sessions/{sessionId}         — session metadata
///   users/{uid}/chat_sessions/{sessionId}/messages/{msgId}  — messages subcollection
class JarvisSessionRepository {
  JarvisSessionRepository(this._firestore);

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _sessions(String uid) =>
      _firestore.collection('users').doc(uid).collection('chat_sessions');

  CollectionReference<Map<String, dynamic>> _messages(
          String uid, String sessionId) =>
      _sessions(uid).doc(sessionId).collection('messages');

  // ── Load ──────────────────────────────────────────────────────────────────

  /// Returns the most recent session's messages, or null if no sessions exist.
  Future<({String sessionId, List<ChatMessage> messages})?> loadRecentSession(
      String uid) async {
    try {
      final snap = await _sessions(uid)
          .orderBy('last_message_at', descending: true)
          .limit(1)
          .get();

      if (snap.docs.isEmpty) return null;
      final sessionId = snap.docs.first.id;

      final msgs = await _loadMessages(uid, sessionId);
      return (sessionId: sessionId, messages: msgs);
    } catch (e) {
      return null;
    }
  }

  /// Loads messages for a given session, oldest-first, capped at 50.
  Future<List<ChatMessage>> _loadMessages(
      String uid, String sessionId) async {
    try {
      final snap = await _messages(uid, sessionId)
          .orderBy('timestamp', descending: false)
          .limit(50)
          .get();

      return snap.docs
          .map((d) => ChatMessage.fromFirestoreMap(d.data()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  // ── Create ────────────────────────────────────────────────────────────────

  /// Creates a new session document and returns its ID.
  Future<String> createSession(String uid, {String title = 'New conversation'}) async {
    final ref = _sessions(uid).doc(); // auto-ID
    await ref.set({
      'title': title,
      'created_at': FieldValue.serverTimestamp(),
      'last_message_at': FieldValue.serverTimestamp(),
      'message_count': 0,
    });
    return ref.id;
  }

  // ── Save ──────────────────────────────────────────────────────────────────

  /// Saves a batch of messages (typically one user + one assistant) to Firestore.
  ///
  /// Also updates session metadata: title (from first user message),
  /// last_message_at, and message_count.
  Future<void> saveMessages(
    String uid,
    String sessionId,
    List<ChatMessage> messages, {
    required bool updateTitle,
    required String title,
  }) async {
    if (messages.isEmpty) return;

    final batch = _firestore.batch();

    for (final msg in messages) {
      // Skip welcome message (assistant, system) — no value persisting it
      if (msg.role == MessageRole.system) continue;
      final ref = _messages(uid, sessionId).doc(msg.id);
      batch.set(ref, msg.toFirestoreMap());
    }

    final sessionRef = _sessions(uid).doc(sessionId);
    batch.update(sessionRef, {
      'last_message_at': FieldValue.serverTimestamp(),
      'message_count': FieldValue.increment(messages.length),
      if (updateTitle) 'title': title,
    });

    await batch.commit();
  }

  // ── List ──────────────────────────────────────────────────────────────────

  /// Lists the 20 most recent sessions (metadata only, no messages).
  Future<List<JarvisSessionSummary>> listSessions(String uid) async {
    try {
      final snap = await _sessions(uid)
          .orderBy('last_message_at', descending: true)
          .limit(20)
          .get();
      return snap.docs.map(JarvisSessionSummary.fromDoc).toList();
    } catch (_) {
      return [];
    }
  }

  /// Loads messages for a specific session (used when user browses history).
  Future<List<ChatMessage>> loadSession(String uid, String sessionId) async {
    return _loadMessages(uid, sessionId);
  }

  // ── Delete ────────────────────────────────────────────────────────────────

  /// Deletes a session document (messages subcollection is NOT deleted here —
  /// use a Cloud Function or batch delete for full cleanup).
  Future<void> deleteSession(String uid, String sessionId) async {
    try {
      await _sessions(uid).doc(sessionId).delete();
    } catch (_) {}
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

final jarvisSessionRepositoryProvider =
    Provider<JarvisSessionRepository>((ref) {
  return JarvisSessionRepository(FirebaseFirestore.instance);
});
