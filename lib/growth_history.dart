import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

/// One finished analysis, kept per account so the user can watch the trend.
class GrowthSnapshot {
  const GrowthSnapshot(this.at, this.followers, this.following, this.unfollowers, this.newFollowers);
  final DateTime at;
  final int followers, following, unfollowers, newFollowers;

  Map<String, dynamic> toJson() =>
      {'t': at.millisecondsSinceEpoch, 'f': followers, 'g': following, 'u': unfollowers, 'n': newFollowers};

  static GrowthSnapshot? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = j['t'];
    if (t is! int) return null;
    int n(String k) => (j[k] as num?)?.toInt() ?? 0;
    return GrowthSnapshot(DateTime.fromMillisecondsSinceEpoch(t), n('f'), n('g'), n('u'), n('n'));
  }
}

/// Stores analysis snapshots and drives the retention bits around them:
/// a check-in streak and an "analysis ready" reminder.
class GrowthHistory {
  GrowthHistory._();

  static const _max = 30;
  static const analysisCooldown = Duration(hours: 30);
  static const _readyNotificationId = 11900;
  static const _readyAtKey = 'growth_next_ready_at_ms';

  static String _key(String userId) => 'growth_history_${userId.isEmpty ? 'default' : userId}';

  static Future<List<GrowthSnapshot>> load(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(_key(userId)) ?? '[]');
      if (raw is! List) return [];
      return raw.map(GrowthSnapshot.fromJson).whereType<GrowthSnapshot>().toList()
        ..sort((a, b) => a.at.compareTo(b.at));
    } catch (_) {
      return [];
    }
  }

  /// Adds a snapshot for the analysis that finished at [analysisAt]. Returns false
  /// when this analysis was already recorded (the same result is reloaded often).
  static Future<bool> record(String userId, DateTime analysisAt,
      {required int followers, required int following, required int unfollowers, required int newFollowers}) async {
    final list = await load(userId);
    if (list.any((s) => s.at.millisecondsSinceEpoch == analysisAt.millisecondsSinceEpoch)) return false;
    list.add(GrowthSnapshot(analysisAt, followers, following, unfollowers, newFollowers));
    list.sort((a, b) => a.at.compareTo(b.at));
    final trimmed = list.length > _max ? list.sublist(list.length - _max) : list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(userId), jsonEncode(trimmed.map((s) => s.toJson()).toList()));
    return true;
  }

  /// Consecutive calendar days (ending today or yesterday) with at least one analysis.
  /// The cooldown is 30 hours, so a "day" here allows one skipped calendar day.
  static int streak(List<GrowthSnapshot> list, {DateTime? now}) {
    if (list.isEmpty) return 0;
    DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
    final days = list.map((s) => day(s.at)).toSet().toList()..sort((a, b) => b.compareTo(a));
    final today = day(now ?? DateTime.now());
    if (today.difference(days.first).inDays > 2) return 0;
    var count = 1;
    for (var i = 1; i < days.length; i++) {
      if (days[i - 1].difference(days[i]).inDays <= 2) {
        count++;
      } else {
        break;
      }
    }
    return count;
  }

  /// Called after a new analysis is recorded.
  static Future<void> onNewAnalysis(FlutterLocalNotificationsPlugin plugin, String langCode, DateTime analysisAt) async {
    final readyAt = analysisAt.add(analysisCooldown);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_readyAtKey, readyAt.millisecondsSinceEpoch);
      await scheduleReminders(plugin, langCode);
    } catch (e) {
      debugPrint('Growth history follow-up failed: $e');
    }
  }

  static bool _tr(String lang) => lang.toLowerCase().startsWith('tr');

  static List<(String, String)> _daily(String lang) => _tr(lang)
      ? const [
          ('Takipten çıkanlar olabilir 👀', 'Bugünkü değişimi görmek için hesabını kontrol et.'),
          ('Takipçi listen değişti mi? 📊', 'Son analizinden bu yana kimler geldi, kimler gitti?'),
          ('Haftalık trendine bak 📈', 'Takipçi grafiğin seni bekliyor.'),
          ('Yeni takipçilerin olabilir ✨', 'Kimlerin seni takip etmeye başladığını gör.'),
          ('Karşılıklılık kontrolü 🤝', 'Seni geri takip etmeyenleri bir dokunuşla gör.'),
          ('Serini kaybetme 🔥', 'Düzenli analiz, değişimi kaçırmamanın en kolay yolu.'),
          ('Hesabının nabzını tut 💓', 'VERDICT ile son durumu öğren.'),
        ]
      : const [
          ('You may have unfollowers 👀', 'Check your account to see today’s changes.'),
          ('Did your followers change? 📊', 'See who came and who left since your last analysis.'),
          ('Check your weekly trend 📈', 'Your follower chart is waiting.'),
          ('You might have new followers ✨', 'See who started following you.'),
          ('Mutuals check 🤝', 'See who doesn’t follow you back in one tap.'),
          ('Keep your streak 🔥', 'Regular analyses are the easiest way not to miss a change.'),
          ('Take your account’s pulse 💓', 'Get the latest with VERDICT.'),
        ];

  static (String, String) _ready(String lang) => _tr(lang)
      ? ('Yeni analizin hazır ✅', 'Bekleme süresi doldu. Takipçi değişimini şimdi gör.')
      : ('Your new analysis is ready ✅', 'The wait is over. See your follower changes now.');

  /// Schedules up to 30 days of reminders: one "analysis ready" notice at the exact moment the
  /// 30-hour cooldown ends, and varied daily nudges only on days when an analysis is actually possible.
  /// Keeps the app's existing notification ids (11000+) and channel.
  static Future<void> scheduleReminders(FlutterLocalNotificationsPlugin plugin, String langCode,
      {int baseId = 11000, int days = 30}) async {
    final prefs = await SharedPreferences.getInstance();
    final readyMs = prefs.getInt(_readyAtKey);
    final now = tz.TZDateTime.now(tz.local);
    final readyAt = readyMs == null ? null : tz.TZDateTime.fromMillisecondsSinceEpoch(tz.local, readyMs);
    for (var i = 0; i < days; i++) {
      await plugin.cancel(id: baseId + i);
    }
    await plugin.cancel(id: _readyNotificationId);
    const details = NotificationDetails(
      android: AndroidNotificationDetails('daily_analysis_channel', 'Daily Analysis',
          channelDescription: 'Daily reminder to check followers', importance: Importance.max, priority: Priority.high),
      iOS: DarwinNotificationDetails(),
    );
    if (readyAt != null && readyAt.isAfter(now)) {
      final (title, body) = _ready(langCode);
      await plugin.zonedSchedule(
        id: _readyNotificationId,
        title: title,
        body: body,
        scheduledDate: readyAt,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    final messages = _daily(langCode);
    for (var i = 0; i < days; i++) {
      final day = tz.TZDateTime(tz.local, now.year, now.month, now.day).add(Duration(days: i));
      final at = _randomTime(day);
      if (!at.isAfter(now)) continue;
      // While the cooldown runs an analysis isn't possible: a nudge would only frustrate.
      if (readyAt != null && at.isBefore(readyAt)) continue;
      // The "ready" notice already covers its own day.
      if (readyAt != null && at.year == readyAt.year && at.month == readyAt.month && at.day == readyAt.day) continue;
      final (title, body) = messages[(day.day + i) % messages.length];
      await plugin.zonedSchedule(
        id: baseId + i,
        title: title,
        body: body,
        scheduledDate: at,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
  }

  static tz.TZDateTime _randomTime(tz.TZDateTime day) {
    const start = 11 * 60, end = 21 * 60 + 30;
    final m = start + Random(day.year * 10000 + day.month * 100 + day.day).nextInt(end - start + 1);
    return tz.TZDateTime(tz.local, day.year, day.month, day.day, m ~/ 60, m % 60);
  }
}

/// Dashboard card: follower trend over recent analyses, change since the last one and the streak.
class GrowthHistoryCard extends StatelessWidget {
  const GrowthHistoryCard({
    super.key,
    required this.history,
    required this.lang,
    required this.cardColor,
    required this.textColor,
    required this.accent,
  });

  final List<GrowthSnapshot> history;
  final String lang;
  final Color cardColor, textColor, accent;

  String _t(String tr, String en) => GrowthHistory._tr(lang) ? tr : en;

  @override
  Widget build(BuildContext context) {
    final recent = history.length > 7 ? history.sublist(history.length - 7) : history;
    final last = recent.isEmpty ? null : recent.last;
    final prev = recent.length >= 2 ? recent[recent.length - 2] : null;
    final delta = (last != null && prev != null) ? last.followers - prev.followers : null;
    final streak = GrowthHistory.streak(history);
    final up = (delta ?? 0) >= 0;
    final deltaColor = delta == null ? textColor.withOpacity(0.5) : (up ? Colors.green : Colors.redAccent);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: accent.withOpacity(0.1), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.insights_rounded, color: accent, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_t('TAKİPÇİ TRENDİN', 'YOUR FOLLOWER TREND'),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 0.6, color: textColor.withOpacity(0.7))),
          ),
          if (streak > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(color: Colors.orange.withOpacity(0.14), borderRadius: BorderRadius.circular(20)),
              child: Text('🔥 ${_t('$streak analiz serisi', '$streak-check streak')}',
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.deepOrange)),
            ),
        ]),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(last == null ? '-' : '${last.followers}',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: accent, height: 1)),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              delta == null
                  ? _t('İkinci analizden sonra değişim görünür', 'Changes appear after your second analysis')
                  : '${up ? '▲' : '▼'} ${delta.abs()} ${_t('son analizden beri', 'since last analysis')}',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: deltaColor),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        SizedBox(height: 56, child: _Bars(values: recent.map((s) => s.followers).toList(), color: accent, muted: textColor.withOpacity(0.12))),
        const SizedBox(height: 8),
        Text(
          _t('Her analiz grafiğe bir çubuk ekler. Düzenli kontrol et, hiçbir değişimi kaçırma.',
              'Every analysis adds a bar. Check regularly so you never miss a change.'),
          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, height: 1.3, color: textColor.withOpacity(0.5)),
        ),
      ]),
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.values, required this.color, required this.muted});
  final List<int> values;
  final Color color, muted;

  @override
  Widget build(BuildContext context) {
    const slots = 7;
    if (values.isEmpty) return const SizedBox.shrink();
    final lo = values.reduce(min), hi = values.reduce(max);
    final span = max(1, hi - lo);
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (var i = 0; i < slots; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: Builder(builder: (_) {
            final idx = i - (slots - values.length);
            if (idx < 0) return Container(height: 8, decoration: BoxDecoration(color: muted, borderRadius: BorderRadius.circular(6)));
            // Bars scale between the lowest and highest value so small changes stay visible.
            final h = 14 + 42 * (values[idx] - lo) / span;
            final isLast = idx == values.length - 1;
            return Container(
              height: h,
              decoration: BoxDecoration(color: isLast ? color : color.withOpacity(0.45), borderRadius: BorderRadius.circular(6)),
            );
          }),
        ),
      ],
    ]);
  }
}
