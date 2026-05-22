import 'dart:convert';
import 'dart:math' as math;
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import 'api_service.dart';
import 'auth_state.dart';
import 'health_service.dart';
import 'onboarding.dart';
import 'points_provider.dart';
import 'utils.dart';
import 'profile_stats_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'shell.dart';
import 'notifications_settings_page.dart';
import 'help_center_page.dart';
import 'health_connect_settings_page.dart';
import 'refer_and_earn_page.dart';
import 'my_network_page.dart';

// API base (managed by ApiService)


final profileDataProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final api = ref.watch(apiServiceProvider);
  final prefs = await SharedPreferences.getInstance();
  try {
    final Map<String, dynamic> data = await api.getProfile();
    // Add cache buster to avatar_url
    if (data['avatar_url'] != null && (data['avatar_url'] as String).startsWith('http')) {
      data['avatar_url'] = '${data['avatar_url']}?v=${DateTime.now().millisecondsSinceEpoch}';
    }
    await prefs.setString('profile_data', jsonEncode(data));
    return data;
  } catch (_) {}
  final cached = prefs.getString('profile_data');
  if (cached != null) return jsonDecode(cached) as Map<String, dynamic>;
  return {};
});

class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  late ScrollController _sc;
  int _chartIdx = 0;
  final PageController _pc = PageController();
  List<dynamic> _history = [];
  bool _loadingHist = true;

  @override
  void initState() {
    super.initState();
    _sc = ScrollController()..addListener(() => setState(() {}));
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final api = ref.read(apiServiceProvider);
      final history = await api.getStepHistory(days: 7);
      if (mounted) {
        setState(() {
          _history = history['daily_logs'] as List? ?? [];
          _loadingHist = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingHist = false);
    }
  }

  @override
  void dispose() {
    _sc.dispose();
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider).valueOrNull;
    final identity = (session?.phone != null && session!.phone!.isNotEmpty) 
        ? session.phone! 
        : (session?.email ?? 'Elite User');
    final profileAsync = ref.watch(profileDataProvider);

    return Scaffold(
      backgroundColor: kBg,
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator(color: kTeal, strokeWidth: 2)),
        error: (_, __) => _body(context, identity, {}, false),
        data: (p) => _body(context, identity, p, profileAsync.isRefreshing),
      ),
    );
  }

  Widget _body(BuildContext ctx, String identity, Map<String, dynamic> p, bool isRefreshing) {
    return RefreshIndicator(
      color: kTeal,
      backgroundColor: const Color(0xFF111111),
      strokeWidth: 3,
      displacement: 40,
      onRefresh: () async {
        try {
          final method = MethodChannel('com.fit24app/steps');
          final localSteps = await method.invokeMethod<int>('getTodaySteps') ?? 0;
          if (localSteps > 0) {
            await ref.read(apiServiceProvider).syncSteps(localSteps);
          }
        } catch (_) {}

        ref.invalidate(profileDataProvider);
        ref.invalidate(profileStatsProvider);
        ref.invalidate(userPointsProvider);
        _loadHistory();
      },
      child: CustomScrollView(
          controller: _sc,
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: _StickyHeaderDelegate(
                child: Container(
                  color: kBg.withOpacity(0.9),
                  padding: EdgeInsets.only(top: MediaQuery.of(ctx).padding.top),
                  child: _topHeader(ctx, p),
                ),
              ),
            ),
            SliverToBoxAdapter(child: _heroProfile(ctx, identity, p, isRefreshing)),
            SliverToBoxAdapter(child: _achievementsSection()),
            SliverToBoxAdapter(child: _historyChart()),
            SliverToBoxAdapter(child: _statsGrid()),
            SliverToBoxAdapter(child: _settingsGroup('Account Settings', [
              _settingTile(Icons.person_outline_rounded, kTeal, 'Edit Profile', 'Manage your info', 
                () => _openEditSheet(ctx, p)),
              _settingTile(Icons.card_giftcard_rounded, kAmber, 'Refer & Earn', 'Invite friends and earn points', 
                () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const ReferAndEarnPage()))),
              _settingTile(Icons.account_tree_rounded, kBlue, 'My Network', 'See your multi-level earnings', 
                () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const MyNetworkPage()))),
              _settingTile(Icons.lock_outline_rounded, kPurple, 'Privacy & Security', '', 
                () => _showPlaceholder(ctx, 'Privacy Policy')),
            ])),
            SliverToBoxAdapter(child: _settingsGroup('Permissions & Data', [
              _settingTile(Icons.favorite_rounded, kPink, 'Health Connect', 'Sync your fitness history', 
                () => Navigator.push(ctx, MaterialPageRoute(builder: (_) => const HealthConnectSettingsPage()))),
              _settingTile(Icons.notifications_none_rounded, kBlue, 'Notifications', 'Manage alerts', 
                () => _manageNotifications(ctx)),
            ])),
            SliverToBoxAdapter(child: _settingsGroup('Support & Feedback', [
              _settingTile(Icons.email_outlined, kTeal, 'Contact Support', 'hello@fit24.global', 
                () => _contactSupport(ctx)),
              _settingTile(Icons.help_outline_rounded, Colors.white38, 'Help Center', '', 
                () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpCenterPage()))),
              _settingTile(Icons.star_border_rounded, kAmber, 'Rate Fit24', 'Version 1.0.2', 
                () => _showPlaceholder(ctx, 'App Store Rating')),
              _settingTile(Icons.logout_rounded, kCoral, 'Sign Out', '', () => _signOut(ctx)),
              _settingTile(Icons.delete_forever_rounded, Colors.white24, 'Delete Account', 'Permanently remove your data', _deleteAccount),
            ])),
            const SliverToBoxAdapter(child: SizedBox(height: 120)),
          ],
        ),
    );
  }


  Widget _topHeader(BuildContext ctx, Map<String, dynamic> p) => const Padding(
    padding: EdgeInsets.fromLTRB(24, 10, 24, 10),
    child: Row(children: [
      Text('My Profile', style: TextStyle(
          fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.5)),
    ]),
  );

  Widget _heroProfile(BuildContext ctx, String identity, Map<String, dynamic> p, bool isRefreshing) {
    final name = p['name'] as String? ?? 'Elite User';
    final city = p['city'] as String? ?? 'San Francisco, CA';
    
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Column(children: [
        GestureDetector(
          onTap: () => _pickAndUploadImage(ctx),
          child: Stack(alignment: Alignment.center, children: [
            Container(
              width: 110, height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: kTeal.withOpacity(0.3), width: 2),
                boxShadow: [BoxShadow(color: kTeal.withOpacity(0.15), blurRadius: 40, spreadRadius: 5)],
              ),
            ),
            AvatarCircle(
              name.substring(0, math.min(2, name.length)).toUpperCase(), 
              kTeal, size: 90, online: true, 
              imagePath: p['avatar_url'] as String?,
              gender: p['gender'] as String?,
            ),
            if (isRefreshing)
              Container(
                width: 90, height: 90,
                decoration: BoxDecoration(
                  color: Colors.black45,
                  shape: BoxShape.circle,
                ),
                child: const Center(child: CircularProgressIndicator(color: kTeal, strokeWidth: 2)),
              ),
            Positioned(
              bottom: 0, right: 0,
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: const BoxDecoration(color: kTeal, shape: BoxShape.circle),
                child: const Icon(Icons.camera_alt_rounded, color: Colors.black, size: 16),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        GestureDetector(
          onTap: () => _openEditSheet(ctx, p),
          child: Text(name, style: const TextStyle(
              fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white)),
        ),
        const SizedBox(height: 4),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.location_on_rounded, size: 14, color: Colors.white.withOpacity(0.4)),
          const SizedBox(width: 4),
          Text(city, style: TextStyle(
              fontSize: 13, color: Colors.white.withOpacity(0.4), fontWeight: FontWeight.w500)),
        ]),
      ]),
    );
  }

  Widget _achievementsSection() {
    final stats = ref.watch(profileStatsProvider);
    final badges = <Widget>[];

    if (stats.totalSteps >= 1) {
      badges.add(_badgeCard('First Step', Icons.directions_walk_rounded, kGreen));
    }
    if (stats.totalSteps >= 10000) {
      badges.add(_badgeCard('Novice', Icons.trending_up_rounded, kTeal));
    }
    if (stats.totalSteps >= 100000) {
      badges.add(_badgeCard('Elite', Icons.emoji_events_rounded, kAmber));
    }
    if (stats.totalPoints >= 50000) {
      badges.add(_badgeCard('Wealthy', Icons.bolt_rounded, kPurple));
    }
    if (stats.totalSessions >= 5) {
      badges.add(_badgeCard('Athlete', Icons.directions_run_rounded, kBlue));
    }

    if (badges.isEmpty) return const SizedBox();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 10, 24, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('MILESTONES', style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white.withOpacity(0.3), letterSpacing: 1.5)),
              Text('${badges.length} Unlocked', style: const TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w800, color: kTeal)),
            ],
          ),
        ),
        SizedBox(
          height: 110,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            children: badges,
          ),
        ),
      ],
    );
  }

  Widget _badgeCard(String name, IconData icon, Color color) => Container(
    width: 90,
    margin: const EdgeInsets.only(right: 12),
    child: Column(children: [
      Container(
        width: 64, height: 64,
        decoration: BoxDecoration(
          color: color.withOpacity(0.15),
          shape: BoxShape.circle,
          border: Border.all(color: color.withOpacity(0.4), width: 2),
          boxShadow: [BoxShadow(color: color.withOpacity(0.2), blurRadius: 15)],
        ),
        child: Icon(icon, color: color, size: 28),
      ),
      const SizedBox(height: 8),
      Text(name, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
    ]),
  );

  Widget _historyChart() {
    if (_loadingHist) return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator(color: kTeal, strokeWidth: 1)));
    if (_history.isEmpty) return const SizedBox();

    return Column(
      children: [
        SizedBox(
          height: 310,
          child: PageView(
            controller: _pc,
            onPageChanged: (i) => setState(() => _chartIdx = i),
            children: [
              _metricProfileSlide(
                'Steps', 
                kTeal, 
                'https://images.unsplash.com/photo-1476480862126-209bfaa8edc8?q=80&w=600',
                'steps',
                (d) => (d['steps'] as num?)?.toInt() ?? 0
              ),
              _metricProfileSlide(
                'Calories', 
                kPink, 
                'https://images.unsplash.com/photo-1517836357463-d25dfeac3438?q=80&w=600',
                'kcal',
                (d) => ((d['steps'] as num?)?.toInt() ?? 0) ~/ 20
              ),
              _metricProfileSlide(
                'Distance', 
                kBlue, 
                'https://images.unsplash.com/photo-1461896836934-ffe607ba8211?q=80&w=600',
                'km',
                (d) => (((d['steps'] as num?)?.toInt() ?? 0) * 0.75) / 1000.0,
                isKm: true
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(3, (i) => _dotChart(i == _chartIdx)),
        ),
      ],
    );
  }

  Widget _dotChart(bool active) => AnimatedContainer(
    duration: const Duration(milliseconds: 300),
    margin: const EdgeInsets.symmetric(horizontal: 4),
    width: active ? 18 : 6, height: 6,
    decoration: BoxDecoration(
      color: active ? kTeal : Colors.white24,
      borderRadius: BorderRadius.circular(10),
    ),
  );

  Widget _metricProfileSlide(String title, Color color, String img, String unit, dynamic Function(dynamic) valFn, {bool isKm = false}) {
    final sorted = _history.reversed.toList();
    final data = sorted.map((d) => valFn(d).toDouble()).toList();
    final max = data.fold(1.0, (m, v) => math.max(m, v));

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
      child: Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: Colors.white.withOpacity(0.05)),
          image: DecorationImage(
            image: NetworkImage(img),
            fit: BoxFit.cover,
            colorFilter: ColorFilter.mode(Colors.black.withOpacity(0.85), BlendMode.darken),
          ),
        ),
        child: Column(
          children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('7-Day $title', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white.withOpacity(0.4), letterSpacing: 1)),
              Icon(Icons.insights_rounded, color: color, size: 18),
            ]),
            const SizedBox(height: 30),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: List.generate(sorted.length, (i) {
                  final v = data[i];
                  final frac = v / max;
                  final h = math.max(6.0, 100 * frac);
                  final date = DateTime.parse(sorted[i]['log_date']);
                  final label = DateFormat('E').format(date).substring(0, 1);

                  return Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Text(isKm ? v.toStringAsFixed(1) : v.round().toString(), 
                        style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Colors.white.withOpacity(0.8))),
                      const SizedBox(height: 8),
                      Container(
                        height: h.toDouble(),
                        width: 12,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(100),
                          color: color,
                          boxShadow: [BoxShadow(color: color.withOpacity(0.3), blurRadius: 8)],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(label, style: TextStyle(fontSize: 10, color: Colors.white.withOpacity(0.3), fontWeight: FontWeight.w600)),
                    ]),
                  );
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statsGrid() {
    final stats = ref.watch(profileStatsProvider);
    final baseAsync = ref.watch(baseProfileStatsProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: baseAsync.when(
        loading: () => const Center(child: CircularProgressIndicator(color: kTeal, strokeWidth: 2)),
        error: (_, __) => const SizedBox(),
        data: (_) => Row(children: [
          Expanded(child: _minimalStat(formatPoints(stats.totalSteps), 'Steps', kTeal)),
          const SizedBox(width: 12),
          Expanded(child: _minimalStat(formatPoints(stats.totalPoints), 'Points', kAmber)),
          const SizedBox(width: 12),
          Expanded(child: _minimalStat(stats.totalSessions.toString(), 'Sessions', kBlue)),
        ]),
      ),
    );
  }

  Widget _minimalStat(String val, String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(vertical: 20),
    decoration: BoxDecoration(
      color: kCard,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Colors.white.withOpacity(0.05)),
    ),
    child: Column(children: [
      Text(val, style: TextStyle(
          fontSize: 18, fontWeight: FontWeight.w900, color: color)),
      const SizedBox(height: 4),
      Text(label, style: TextStyle(
          fontSize: 11, color: Colors.white.withOpacity(0.4), fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _settingsGroup(String title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(26, 24, 24, 12),
        child: Text(title.toUpperCase(), style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white.withOpacity(0.3), letterSpacing: 1.5)),
      ),
      Container(
        margin: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withOpacity(0.05)),
        ),
        child: Column(children: children),
      ),
    ],
  );

  Widget _settingTile(IconData icon, Color color, String title, String subtitle, VoidCallback? onTap) => ListTile(
    onTap: onTap,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
    leading: Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 20),
    ),
    title: Text(title, style: const TextStyle(
        fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
    subtitle: subtitle.isNotEmpty ? Text(subtitle, style: TextStyle(
        fontSize: 12, color: Colors.white.withOpacity(0.3))) : null,
    trailing: Icon(Icons.chevron_right_rounded, color: Colors.white.withOpacity(0.2), size: 20),
  );

  Future<void> _manageHealthConnect(BuildContext ctx) async {
    final authorized = await HealthService.isAuthorized();
    if (authorized) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(content: Text('Health Connect is already connected!'), backgroundColor: kTeal),
        );
      }
      return;
    }

    final ok = await HealthService.connectAndSync();
    if (ok && ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        const SnackBar(content: Text('Health Connect synced successfully!'), backgroundColor: kTeal),
      );
    }
  }

  Future<void> _manageNotifications(BuildContext ctx) async {
    Navigator.push(ctx, MaterialPageRoute(builder: (_) => const NotificationsSettingsPage()));
  }

  Future<void> _pickAndUploadImage(BuildContext ctx) async {
    try {
      final picker = ImagePicker();
      final image = await picker.pickImage(source: ImageSource.gallery, imageQuality: 70);
      
      if (image == null) return;
      
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(content: Text('Uploading profile picture...'), duration: Duration(seconds: 2)),
        );
      }
      
      final api = ref.read(apiServiceProvider);
      final response = await api.uploadAvatar(image.path);
      
      // Update local cache immediately by merging the new avatar_url
      final prefs = await SharedPreferences.getInstance();
      final cachedStr = prefs.getString('profile_data');
      if (cachedStr != null && response['avatar_url'] != null) {
        final Map<String, dynamic> cached = jsonDecode(cachedStr);
        String newUrl = response['avatar_url'];
        if (newUrl.startsWith('http')) {
          newUrl = '$newUrl?v=${DateTime.now().millisecondsSinceEpoch}';
        }
        cached['avatar_url'] = newUrl;
        await prefs.setString('profile_data', jsonEncode(cached));
      }
      
      ref.invalidate(profileDataProvider);
      
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(content: Text('Profile picture updated!'), backgroundColor: kTeal),
        );
      }
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('Upload failed: $e'), backgroundColor: kCoral),
        );
      }
    }
  }

  Widget _circleBtn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 44, height: 44,
      decoration: BoxDecoration(
        color: kCard,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: Icon(icon, color: Colors.white.withOpacity(0.7), size: 20),
    ),
  );

  void _openEditSheet(BuildContext ctx, Map<String, dynamic> p) {
    showModalBottomSheet(
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditProfileSheet(profile: p, providerRef: ref),
    );
  }

  Future<void> _signOut(BuildContext ctx) async {
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (_) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Sign Out', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
        content: Text('Are you sure you want to end your session?', 
          style: TextStyle(color: Colors.white.withOpacity(0.5))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), 
            child: Text('Cancel', style: TextStyle(color: Colors.white.withOpacity(0.4)))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), 
            child: const Text('Sign Out', style: TextStyle(color: kCoral, fontWeight: FontWeight.w900))),
        ],
      ),
    );
    if (ok == true) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(kOnboardingDoneKey);
      await prefs.remove('profile_data');
      await ref.read(authProvider.notifier).signOut();
    }
  }

  Future<void> _deleteAccount() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Delete Account', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
        content: const Text('Are you absolutely sure? This will permanently delete all your fitness data, rewards, and profile. This action cannot be undone.', 
          style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), 
            child: Text('Cancel', style: TextStyle(color: Colors.white.withOpacity(0.4)))),
          TextButton(onPressed: () => Navigator.pop(context, true), 
            child: const Text('DELETE', style: TextStyle(color: kCoral, fontWeight: FontWeight.w900))),
        ],
      ),
    );
    if (ok == true) {
      try {
        final api = ref.read(apiServiceProvider);
        await api.deleteAccount();
        final prefs = await SharedPreferences.getInstance();
        await prefs.clear(); // Clear all local data
        await ref.read(authProvider.notifier).signOut();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
        }
      }
    }
  }

  void _showPlaceholder(BuildContext ctx, String feature) {
    showDialog(
      context: ctx,
      builder: (_) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(feature, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text('The $feature module is coming in the next update!', style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK', style: TextStyle(color: kTeal))),
        ],
      ),
    );
  }

  Future<void> _contactSupport(BuildContext ctx) async {
    final Uri emailLaunchUri = Uri(
      scheme: 'mailto',
      path: 'hello@fit24.global',
      query: 'subject=Fit24 Support Request',
    );
    try {
      if (await canLaunchUrl(emailLaunchUri)) {
        await launchUrl(emailLaunchUri);
      } else {
        if (ctx.mounted) {
          ScaffoldMessenger.of(ctx).showSnackBar(
            const SnackBar(content: Text('Could not open email client.'), backgroundColor: kCoral),
          );
        }
      }
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          const SnackBar(content: Text('Could not open email client.'), backgroundColor: kCoral),
        );
      }
    }
  }
}

// ── EDIT PROFILE SHEET (Keeping existing logic but slightly refining UI) ──────
class _EditProfileSheet extends ConsumerStatefulWidget {
  final Map<String, dynamic> profile;
  final WidgetRef providerRef;
  const _EditProfileSheet({required this.profile, required this.providerRef});
  @override
  ConsumerState<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends ConsumerState<_EditProfileSheet> {
  late String _name;
  late String _gender;
  late int _age;
  late double _weight;
  late int _height;
  late int _goal;
  late String _city;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.profile;
    _name = p['name'] as String? ?? '';
    _gender = p['gender'] as String? ?? '';
    _age = p['age'] as int? ?? 26;
    _weight = (p['weight_kg'] as num? ?? 70).toDouble();
    _height = p['height_cm'] as int? ?? 170;
    _goal = p['daily_goal'] as int? ?? 8000;
    _city = p['city'] as String? ?? '';
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final api = ref.read(apiServiceProvider);
      final data = await api.updateProfile({
        'name': _name, 'gender': _gender, 'age': _age, 'weight_kg': _weight,
        'height_cm': _height, 'daily_goal': _goal, 'city': _city,
      });
      
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('profile_data', jsonEncode(data));
      ref.invalidate(profileDataProvider);
      if (mounted) Navigator.pop(context);
    } catch (_) {} finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.9, maxChildSize: 0.9, minChildSize: 0.5,
      builder: (_, ctrl) => Container(
        decoration: BoxDecoration(
          color: kSurface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: Column(children: [
          const SizedBox(height: 12),
          Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(10))),
          Padding(
            padding: const EdgeInsets.all(24),
            child: Row(children: [
              const Text('Edit Profile', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white)),
              const Spacer(),
              _saveBtn(),
            ]),
          ),
          Expanded(child: ListView(controller: ctrl, padding: const EdgeInsets.symmetric(horizontal: 24), children: [
            _field('FULL NAME', _name, (v) => _name = v),
            _field('CITY', _city, (v) => _city = v),
            const SizedBox(height: 10),
            _genderSelector(),
            const SizedBox(height: 20),
            _statEdit('Age', '$_age', () => setState(() => _age--), () => setState(() => _age++)),
            _statEdit('Weight (kg)', _weight.toStringAsFixed(1), () => setState(() => _weight -= 0.5), () => setState(() => _weight += 0.5)),
            _statEdit('Height (cm)', '$_height', () => setState(() => _height--), () => setState(() => _height++)),
            _statEdit('Daily Goal', '$_goal', () => setState(() => _goal -= 500), () => setState(() => _goal += 500)),
          ])),
        ]),
      ),
    );
  }

  Widget _saveBtn() => GestureDetector(
    onTap: _saving ? null : _save,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: BoxDecoration(color: kTeal, borderRadius: BorderRadius.circular(14)),
      child: _saving 
        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
        : const Text('Save', style: TextStyle(fontWeight: FontWeight.w900, color: Colors.black)),
    ),
  );

  Widget _field(String label, String initial, Function(String) onCh) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white.withOpacity(0.3), letterSpacing: 1.5)),
    const SizedBox(height: 8),
    TextField(
      controller: TextEditingController(text: initial)..selection = TextSelection.collapsed(offset: initial.length),
      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
      onChanged: onCh,
      decoration: InputDecoration(
        filled: true, fillColor: kCard,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      ),
    ),
    const SizedBox(height: 16),
  ]);

  Widget _genderSelector() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text('GENDER', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white.withOpacity(0.3), letterSpacing: 1.5)),
    const SizedBox(height: 12),
    Row(children: [
      Expanded(child: _genderBtn('Male', Icons.male_rounded, kBlue)),
      const SizedBox(width: 12),
      Expanded(child: _genderBtn('Female', Icons.female_rounded, kPink)),
    ]),
  ]);

  Widget _genderBtn(String g, IconData i, Color c) {
    final sel = _gender.toLowerCase() == g.toLowerCase();
    return GestureDetector(
      onTap: () => setState(() => _gender = g),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: sel ? c.withOpacity(0.15) : kCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: sel ? c.withOpacity(0.5) : Colors.white10),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(i, color: sel ? c : Colors.white.withOpacity(0.3), size: 18),
          const SizedBox(width: 8),
          Text(g, style: TextStyle(color: sel ? Colors.white : Colors.white.withOpacity(0.3), fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }


  Widget _statEdit(String l, String v, VoidCallback onMin, VoidCallback onPlus) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(children: [
      Text(l, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      const Spacer(),
      _roundBtn(Icons.remove, onMin),
      const SizedBox(width: 16),
      Text(v, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
      const SizedBox(width: 16),
      _roundBtn(Icons.add, onPlus),
    ]),
  );

  Widget _roundBtn(IconData i, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 32, height: 32,
      decoration: BoxDecoration(color: kCard, shape: BoxShape.circle, border: Border.all(color: Colors.white10)),
      child: Icon(i, color: Colors.white, size: 16),
    ),
  );
}

class _StickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  _StickyHeaderDelegate({required this.child});

  @override
  double get minExtent => 80;
  @override
  double get maxExtent => 80;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return child;
  }

  @override
  bool shouldRebuild(_StickyHeaderDelegate oldDelegate) => false;
}