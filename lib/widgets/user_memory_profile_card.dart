/// UserMemoryProfileCard — shows what the analyst memory system knows about the user.
///
/// Sections:
///   1. Profile    — experience level, risk tolerance, trading style, primary market
///   2. Topic Map  — skill bars per tracked concept (RSI, MACD, DCF, etc.)
///   3. Recent     — last 5 trade_history entries from ChromaDB timeline
///
/// Placed on the Profile screen below the existing "Analyst Memory" tile.
library;

import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../models/user_topic_progress.dart';
import '../utils/backend_http.dart';

// ── Level colors ──────────────────────────────────────────────────────────────

Color _levelColor(String level) {
  switch (level) {
    case 'advanced':   return const Color(0xFF26A69A);
    case 'proficient': return const Color(0xFF42A5F5);
    case 'familiar':   return const Color(0xFFFFA726);
    default:           return Colors.white24;
  }
}

double _levelFraction(String level, int count) {
  if (count == 0) return 0;
  // Soft cap at 30 mentions = full bar
  return (count / 30.0).clamp(0.0, 1.0);
}


class UserMemoryProfileCard extends StatefulWidget {
  const UserMemoryProfileCard({super.key});

  @override
  State<UserMemoryProfileCard> createState() => _UserMemoryProfileCardState();
}

class _UserMemoryProfileCardState extends State<UserMemoryProfileCard> {
  bool _expanded = false;

  // Profile facts
  Map<String, String> _profile = {};
  // Topics
  List<TopicProgressEntry> _topics = [];
  // Lesson suggestions
  List<LessonSuggestion> _suggestions = [];
  // Recent trade analyses
  List<Map<String, dynamic>> _recent = [];

  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    try {
      final headers = await _authHeaders();
      final results = await Future.wait([
        BackendHttp.get('/api/voice/memory/context', headers: headers),
        BackendHttp.get('/api/analyst/topics/me', headers: headers),
        BackendHttp.get('/api/analyst/topics/suggestions/me', headers: headers),
        BackendHttp.get(
            '/api/voice/memory/timeline?category=trade_history&limit=5',
            headers: headers),
      ]);

      if (!mounted) return;
      setState(() {
        // Profile
        if (results[0] != null && results[0]!.statusCode == 200) {
          final body = jsonDecode(results[0]!.body) as Map<String, dynamic>;
          final profileList = body['profile_memory'] as List? ?? [];
          _profile = {
            for (final e in profileList)
              if (e is Map && e['key'] != null)
                e['key'] as String: e['value'] as String? ?? ''
          };
        }
        // Topics
        if (results[1] != null && results[1]!.statusCode == 200) {
          final list = jsonDecode(results[1]!.body) as List;
          _topics = list.map((e) => TopicProgressEntry.fromJson(e as Map<String, dynamic>)).toList();
        }
        // Suggestions
        if (results[2] != null && results[2]!.statusCode == 200) {
          final list = jsonDecode(results[2]!.body) as List;
          _suggestions = list.map((e) => LessonSuggestion.fromJson(e as Map<String, dynamic>)).toList();
        }
        // Recent
        if (results[3] != null && results[3]!.statusCode == 200) {
          final body = jsonDecode(results[3]!.body) as Map<String, dynamic>;
          _recent = ((body['entries'] as List?) ?? [])
              .map((e) => e as Map<String, dynamic>)
              .toList();
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<Map<String, String>> _authHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return {'Content-Type': 'application/json'};
    try {
      final token = await user.getIdToken();
      return {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};
    } catch (_) {
      return {'Content-Type': 'application/json'};
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasProfile = _profile.isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF111925),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1E2D3D)),
      ),
      child: Column(
        children: [
          _Header(
            expanded: _expanded,
            hasData: hasProfile || _topics.isNotEmpty,
            onToggle: () => setState(() => _expanded = !_expanded),
          ),
          if (_expanded) ...[
            const Divider(color: Color(0xFF1E2D3D), height: 1),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF12A28C)),
                  ),
                ),
              )
            else ...[
              _ProfileSection(profile: _profile),
              if (_topics.isNotEmpty) ...[
                const Divider(color: Color(0xFF1E2D3D), height: 1),
                _TopicMapSection(topics: _topics),
              ],
              if (_suggestions.isNotEmpty) ...[
                const Divider(color: Color(0xFF1E2D3D), height: 1),
                _SuggestionsSection(suggestions: _suggestions),
              ],
              if (_recent.isNotEmpty) ...[
                const Divider(color: Color(0xFF1E2D3D), height: 1),
                _RecentSection(entries: _recent),
              ],
            ],
          ],
        ],
      ),
    );
  }
}


// ── Header ────────────────────────────────────────────────────────────────────

class _Header extends StatelessWidget {
  const _Header({required this.expanded, required this.hasData, required this.onToggle});
  final bool expanded;
  final bool hasData;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            const Icon(Icons.psychology_outlined, color: Color(0xFF12A28C), size: 18),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Advisor Memory',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14),
              ),
            ),
            if (hasData)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF12A28C).withAlpha(30),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text('Active', style: TextStyle(color: Color(0xFF12A28C), fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            const SizedBox(width: 8),
            Icon(
              expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
              color: Colors.white38,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}


// ── Profile section ───────────────────────────────────────────────────────────

class _ProfileSection extends StatelessWidget {
  const _ProfileSection({required this.profile});
  final Map<String, String> profile;

  @override
  Widget build(BuildContext context) {
    if (profile.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Your advisor is still learning about you.\nKeep analyzing stocks to build your profile.',
          style: TextStyle(color: Colors.white38, fontSize: 12),
          textAlign: TextAlign.center,
        ),
      );
    }

    final chips = <_ProfileChip>[];
    if (profile['experience_level'] != null) {
      chips.add(_ProfileChip(label: profile['experience_level']!, icon: Icons.school_outlined, color: const Color(0xFF42A5F5)));
    }
    if (profile['risk_tolerance'] != null) {
      chips.add(_ProfileChip(label: profile['risk_tolerance']!, icon: Icons.shield_outlined, color: const Color(0xFFFFA726)));
    }
    if (profile['trading_style'] != null) {
      chips.add(_ProfileChip(label: profile['trading_style']!.replaceAll('_', ' '), icon: Icons.trending_up_rounded, color: const Color(0xFF26A69A)));
    }
    if (profile['primary_market'] != null) {
      chips.add(_ProfileChip(label: profile['primary_market']!, icon: Icons.bar_chart_rounded, color: Colors.white54));
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Profile', style: TextStyle(color: Colors.white54, fontSize: 11, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ],
      ),
    );
  }
}

class _ProfileChip extends StatelessWidget {
  const _ProfileChip({required this.label, required this.icon, required this.color});
  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 13),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}


// ── Topic map section ─────────────────────────────────────────────────────────

class _TopicMapSection extends StatelessWidget {
  const _TopicMapSection({required this.topics});
  final List<TopicProgressEntry> topics;

  @override
  Widget build(BuildContext context) {
    // Show top 6 topics by count
    final top = topics.take(6).toList();
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Topic Expertise', style: TextStyle(color: Colors.white54, fontSize: 11, letterSpacing: 0.8)),
          const SizedBox(height: 12),
          ...top.map((t) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _TopicBar(entry: t),
              )),
        ],
      ),
    );
  }
}

class _TopicBar extends StatelessWidget {
  const _TopicBar({required this.entry});
  final TopicProgressEntry entry;

  @override
  Widget build(BuildContext context) {
    final color = _levelColor(entry.level);
    final fraction = _levelFraction(entry.level, entry.count);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(entry.displayName, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            Text(entry.level, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: fraction,
            backgroundColor: const Color(0xFF1A2232),
            valueColor: AlwaysStoppedAnimation<Color>(color),
            minHeight: 5,
          ),
        ),
      ],
    );
  }
}


// ── Lesson suggestions section ────────────────────────────────────────────────

class _SuggestionsSection extends StatelessWidget {
  const _SuggestionsSection({required this.suggestions});
  final List<LessonSuggestion> suggestions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Suggested Lessons', style: TextStyle(color: Colors.white54, fontSize: 11, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          ...suggestions.take(3).map((s) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    const Icon(Icons.lightbulb_outline_rounded, color: Color(0xFFFFA726), size: 14),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Deep dive: ${s.topic.replaceAll('_', ' ')}',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                    const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white24, size: 12),
                  ],
                ),
              )),
        ],
      ),
    );
  }
}


// ── Recent analyses section ───────────────────────────────────────────────────

class _RecentSection extends StatelessWidget {
  const _RecentSection({required this.entries});
  final List<Map<String, dynamic>> entries;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Recent Analyses', style: TextStyle(color: Colors.white54, fontSize: 11, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: entries.map((e) {
              final sym = e['symbol'] as String? ?? '?';
              final ts = e['timestamp'] as int? ?? 0;
              final daysAgo = ts > 0
                  ? ((DateTime.now().millisecondsSinceEpoch / 1000 - ts) / 86400).round()
                  : 0;
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A2232),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF2A3444)),
                ),
                child: Text(
                  '$sym · ${daysAgo}d ago',
                  style: const TextStyle(color: Colors.white60, fontSize: 11),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}
