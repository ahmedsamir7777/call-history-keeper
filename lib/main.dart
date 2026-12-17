import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'call_logic.dart';
import 'updater.dart';

const _channel = MethodChannel('com.ahmed.call_history_keeper/app');

const _bg = Color(0xFF0B0F14);
const _surface = Color(0xFF151D26);
const _card = Color(0xFF18222E);
const _accent = Color(0xFF10B981);
const _textMuted = Color(0xFF94A3B8);

void main() => runApp(const CallKeeperApp());

class CallKeeperApp extends StatelessWidget {
  const CallKeeperApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _accent,
      brightness: Brightness.dark,
    ).copyWith(surface: _surface, primary: _accent);
    return MaterialApp(
      title: 'سجل مكالماتي',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar', 'EG'),
      supportedLocales: const [Locale('ar', 'EG'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: _bg,
        appBarTheme: const AppBarTheme(
          backgroundColor: _bg,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        cardTheme: CardThemeData(
          color: _card,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF243140)),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: _surface,
          hintStyle: const TextStyle(color: _textMuted),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF243140)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: Color(0xFF243140)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _accent),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: _accent,
            foregroundColor: const Color(0xFF04241A),
            textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: _card,
          contentTextStyle: const TextStyle(color: Colors.white, fontSize: 15),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          behavior: SnackBarBehavior.floating,
        ),
      ),
      home: const HomePage(),
    );
  }
}

IconData typeIcon(int type) {
  switch (type) {
    case typeOutgoing:
      return Icons.call_made;
    case typeIncoming:
    case typeAnsweredExternally:
      return Icons.call_received;
    case typeMissed:
      return Icons.call_missed;
    case typeRejected:
      return Icons.call_end;
    case typeBlocked:
      return Icons.block;
    case typeVoicemail:
      return Icons.voicemail;
    default:
      return Icons.call;
  }
}

Color typeColor(int type) {
  switch (type) {
    case typeOutgoing:
      return _accent;
    case typeIncoming:
    case typeAnsweredExternally:
      return const Color(0xFF38BDF8);
    case typeMissed:
      return const Color(0xFFF87171);
    case typeRejected:
      return const Color(0xFFFB923C);
    case typeBlocked:
      return const Color(0xFF94A3B8);
    default:
      return const Color(0xFFC084FC);
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  bool _loading = true;
  bool _unlocked = false;
  bool _lockEnabled = false;
  bool _hasCallLog = false;
  bool _hasPhoneState = false;
  bool _batteryUnrestricted = true;
  bool _permissionDenied = false;
  bool _viewSavedAnyway = false;
  bool _showSettings = false;
  bool _syncing = false;
  bool _updateChecked = false;
  int _lastSyncMillis = 0;
  int _total = 0;
  int _outgoingCount = 0;
  List<CallEntry> _calls = [];
  CallFilter _filter = CallFilter.outgoing;
  String _query = '';
  final _searchController = TextEditingController();
  UpdateInfo? _update;
  double? _updateProgress;
  String? _updateStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(initial: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_loading) {
      // Back from a call / settings / file picker: refresh + catch-up sync.
      _load();
    }
  }

  void _applyState(Map<dynamic, dynamic> s) {
    _hasCallLog = s['hasCallLogPermission'] as bool? ?? false;
    _hasPhoneState = s['hasPhoneStatePermission'] as bool? ?? false;
    _batteryUnrestricted = s['batteryUnrestricted'] as bool? ?? true;
    _lockEnabled = s['lockEnabled'] as bool? ?? false;
    _lastSyncMillis = (s['lastSyncMillis'] as num?)?.toInt() ?? 0;
    _total = (s['total'] as num?)?.toInt() ?? 0;
    _outgoingCount = (s['outgoingCount'] as num?)?.toInt() ?? 0;
  }

  Future<void> _load({bool initial = false}) async {
    try {
      final s = await _channel.invokeMapMethod<String, dynamic>('getState');
      if (!mounted || s == null) return;
      setState(() => _applyState(s));
      if (_hasCallLog) {
        await _sync(manual: false);
      }
      await _reloadCalls();
      if (!mounted) return;
      setState(() => _loading = false);
      if (initial) _maybeCheckUpdate();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reloadCalls() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('getCalls') ?? [];
      if (!mounted) return;
      setState(() {
        _calls = raw
            .whereType<Map<dynamic, dynamic>>()
            .map(CallEntry.fromMap)
            .toList();
      });
    } catch (_) {
      // Keep showing what we have.
    }
  }

  Future<void> _refreshState() async {
    final s = await _channel.invokeMapMethod<String, dynamic>('getState');
    if (!mounted || s == null) return;
    setState(() => _applyState(s));
  }

  Future<void> _sync({required bool manual}) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('syncNow');
      final added = (r?['added'] as num?)?.toInt() ?? 0;
      await _refreshState();
      await _reloadCalls();
      if (manual && mounted) {
        _snack(added > 0
            ? 'تمت المزامنة: اتضاف $added مكالمة جديدة'
            : 'تمت المزامنة: مفيش مكالمات جديدة');
      }
    } on PlatformException catch (e) {
      if (manual && mounted) _snack(e.message ?? 'المزامنة فشلت');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _requestPermissions() async {
    try {
      final s =
          await _channel.invokeMapMethod<String, dynamic>('requestPermissions');
      if (!mounted || s == null) return;
      setState(() {
        _applyState(s);
        _permissionDenied = !_hasCallLog;
      });
      await _reloadCalls();
      if (_hasCallLog && mounted) {
        _snack('تمام! اتحفظ $_total مكالمة من سجل الهاتف جوه التطبيق');
        _maybeCheckUpdate();
      }
    } on PlatformException catch (e) {
      if (mounted) _snack(e.message ?? 'طلب الإذن فشل');
    }
  }

  Future<void> _maybeCheckUpdate() async {
    if (_updateChecked) return;
    if (_lockEnabled && !_unlocked) return; // after unlock
    _updateChecked = true;
    final check = await checkForUpdate();
    if (!mounted) return;
    if (check.status == UpdateCheckStatus.updateAvailable) {
      setState(() => _update = check.info);
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  String get _lastSyncText {
    if (_lastSyncMillis <= 0) return 'لسه ما حصلتش مزامنة';
    final d = DateTime.fromMillisecondsSinceEpoch(_lastSyncMillis);
    return 'آخر مزامنة: ${dayLabel(d, DateTime.now())} ${formatTime(d)}';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_lockEnabled && !_unlocked) {
      return PinUnlockPage(
        onUnlocked: () {
          setState(() => _unlocked = true);
          _maybeCheckUpdate();
        },
      );
    }
    if (!_hasCallLog && !_viewSavedAnyway) return _buildOnboarding();
    if (_showSettings) return _buildSettings();
    return _buildHome();
  }

  // ---------- Onboarding / permissions ----------

  Widget _buildOnboarding() {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 32, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 92,
                  height: 92,
                  decoration: const BoxDecoration(
                    color: _accent,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.call, size: 48, color: Colors.white),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'سجل مكالماتي',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'نسخة خاصة من سجل مكالماتك تفضل موجودة جوه التطبيق، '
                'حتى لو مسحت المكالمة من سجل الهاتف.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, color: _textMuted, height: 1.5),
              ),
              const SizedBox(height: 28),
              _permissionCard(
                icon: Icons.history,
                title: 'إذن سجل المكالمات',
                body:
                    'عشان التطبيق يقرأ مكالماتك ويحفظ نسخة منها عنده. أول مرة هيستورد كل المكالمات الموجودة حاليًا.',
                granted: _hasCallLog,
              ),
              const SizedBox(height: 12),
              _permissionCard(
                icon: Icons.phone_in_talk,
                title: 'إذن حالة الهاتف',
                body:
                    'عشان يعرف إن المكالمة خلصت ويسجلها على طول، قبل ما تتمسح من سجل الهاتف.',
                granted: _hasPhoneState,
              ),
              const SizedBox(height: 12),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.lock_outline, color: _accent),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'بياناتك على موبايلك بس. مفيش سيرفر ومفيش رفع لأي حاجة، '
                          'والتصدير أو الاستيراد اختياري وبقرارك أنت بس.',
                          style: TextStyle(fontSize: 15, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              if (_permissionDenied) ...[
                const Text(
                  'الإذن ما اتفعّلش، فالتطبيق مش هيقدر يسجل المكالمات. '
                  'جرّب تاني، ولو ما ظهرش طلب الإذن فعّله من إعدادات التطبيق.',
                  style: TextStyle(color: Color(0xFFF87171), fontSize: 15, height: 1.5),
                ),
                const SizedBox(height: 14),
              ],
              FilledButton.icon(
                onPressed: _requestPermissions,
                icon: const Icon(Icons.verified_user_outlined),
                label: Text(_permissionDenied ? 'جرّب تاني' : 'منح الأذونات والبدء'),
              ),
              if (_permissionDenied) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () =>
                      _channel.invokeMethod('openAppSettings'),
                  icon: const Icon(Icons.settings_outlined),
                  label: const Text('فتح إعدادات التطبيق'),
                ),
              ],
              if (_total > 0) ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () => setState(() => _viewSavedAnyway = true),
                  child: Text('عرض المكالمات المحفوظة ($_total)'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _permissionCard({
    required IconData icon,
    required String title,
    required String body,
    required bool granted,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              backgroundColor: _accent.withValues(alpha: 0.15),
              child: Icon(icon, color: _accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(title,
                            style: const TextStyle(
                                fontSize: 17, fontWeight: FontWeight.bold)),
                      ),
                      if (granted)
                        const Icon(Icons.check_circle, color: _accent, size: 20),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(body,
                      style: const TextStyle(
                          fontSize: 14, color: _textMuted, height: 1.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- Home ----------

  Widget _buildHome() {
    final visible = filterCalls(_calls, _filter, _query);
    final items = <Object>[];
    String? lastDay;
    final now = DateTime.now();
    for (final e in visible) {
      final label = dayLabel(e.dateTime, now);
      if (label != lastDay) {
        items.add(label);
        lastDay = label;
      }
      items.add(e);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل مكالماتي'),
        actions: [
          IconButton(
            tooltip: 'مزامنة دلوقتي',
            onPressed: _syncing ? null : () => _sync(manual: true),
            icon: _syncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
          ),
          IconButton(
            tooltip: 'الإعدادات',
            onPressed: () => setState(() => _showSettings = true),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              children: [
                _statsCard(),
                if (_update != null) ...[
                  const SizedBox(height: 12),
                  _updateBanner(),
                ],
                if (!_batteryUnrestricted) ...[
                  const SizedBox(height: 12),
                  _batteryCard(),
                ],
                if (!_hasCallLog) ...[
                  const SizedBox(height: 12),
                  _permissionWarningCard(),
                ],
                const SizedBox(height: 14),
                TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'ابحث برقم أو اسم…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 42,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final f in CallFilter.values) ...[
                        ChoiceChip(
                          label: Text(filterLabel(f)),
                          selected: _filter == f,
                          onSelected: (_) => setState(() => _filter = f),
                          selectedColor: _accent,
                          labelStyle: TextStyle(
                            color: _filter == f
                                ? const Color(0xFF04241A)
                                : Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          backgroundColor: _surface,
                          side: const BorderSide(color: Color(0xFF243140)),
                          showCheckmark: false,
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: visible.isEmpty
                ? _emptyState()
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final item = items[i];
                      if (item is String) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                          child: Text(
                            item,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: _textMuted,
                            ),
                          ),
                        );
                      }
                      return _callTile(item as CallEntry);
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _statsCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF064E3B), Color(0xFF0B2E2A)],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF14532D)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$_total مكالمة محفوظة',
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'منها $_outgoingCount صادرة • $_lastSyncText',
                  style: const TextStyle(fontSize: 13, color: Color(0xFFA7F3D0)),
                ),
              ],
            ),
          ),
          const Icon(Icons.shield_outlined, size: 40, color: _accent),
        ],
      ),
    );
  }

  Widget _updateBanner() {
    final update = _update!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.system_update, color: _accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'في تحديث جديد: إصدار ${update.version}',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (_updateProgress != null) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _updateProgress),
              const SizedBox(height: 6),
              Text('جاري التنزيل… ${(_updateProgress! * 100).round()}٪',
                  style: const TextStyle(color: _textMuted)),
            ] else ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _downloadUpdate(update),
                child: const Text('حدّث دلوقتي'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _batteryCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.battery_alert_outlined, color: Color(0xFFFBBF24)),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'البطارية ممكن توقف التسجيل في الخلفية',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'خلّي التطبيق «غير مقيد» في إعدادات البطارية عشان كل مكالمة تتسجل على طول.',
              style: TextStyle(color: _textMuted, height: 1.5),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => _channel.invokeMethod('requestBatteryExemption'),
              child: const Text('فتح إعدادات البطارية'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _permissionWarningCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'إذن سجل المكالمات مش مفعّل، فالمكالمات الجديدة مش هتتسجل. '
              'المحفوظ عندك لسه موجود زي ما هو.',
              style: TextStyle(fontSize: 15, height: 1.5),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _requestPermissions,
              child: const Text('تفعيل الإذن'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() {
    final searching = _query.trim().isNotEmpty;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching ? Icons.search_off : Icons.call_outlined,
              size: 56,
              color: _textMuted,
            ),
            const SizedBox(height: 16),
            Text(
              searching
                  ? 'مفيش مكالمات مطابقة لبحثك'
                  : _total == 0
                      ? 'لسه مفيش مكالمات محفوظة'
                      : 'مفيش مكالمات في القسم ده',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              searching
                  ? 'جرّب رقم أو اسم تاني، أو غيّر القسم من فوق.'
                  : 'أول ما تعمل أو تستقبل مكالمة هتظهر هنا وتفضل محفوظة.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: _textMuted, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _callTile(CallEntry e) {
    final color = typeColor(e.type);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          onTap: () => _showDetails(e),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          leading: CircleAvatar(
            radius: 24,
            backgroundColor: color.withValues(alpha: 0.15),
            child: Icon(typeIcon(e.type), color: color),
          ),
          title: e.name.trim().isNotEmpty
              ? Text(
                  e.name.trim(),
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                )
              : Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    e.number,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              [
                if (e.name.trim().isNotEmpty) e.number,
                typeLabel(e.type),
                formatTime(e.dateTime),
                if (e.durationSec > 0) formatDuration(e.durationSec),
              ].join(' • '),
              style: const TextStyle(color: _textMuted, fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          trailing: const Icon(Icons.chevron_left, color: _textMuted),
        ),
      ),
    );
  }

  // ---------- Call details ----------

  void _showDetails(CallEntry e) {
    final color = typeColor(e.type);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFF334155),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: CircleAvatar(
                  radius: 32,
                  backgroundColor: color.withValues(alpha: 0.15),
                  child: Icon(typeIcon(e.type), color: color, size: 32),
                ),
              ),
              const SizedBox(height: 12),
              if (e.name.trim().isNotEmpty)
                Text(
                  e.name.trim(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.bold),
                ),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  e.number,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: e.name.trim().isNotEmpty ? 18 : 22,
                    fontWeight: FontWeight.bold,
                    color: e.name.trim().isNotEmpty ? _textMuted : Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              _detailRow(Icons.call_outlined, 'النوع', typeLabel(e.type)),
              _detailRow(Icons.calendar_today_outlined, 'التاريخ والوقت',
                  formatDateTime(e.dateTime)),
              _detailRow(Icons.timer_outlined, 'المدة',
                  formatDuration(e.durationSec)),
              if (e.simLabel.isNotEmpty && e.simLabel.length <= 24)
                _detailRow(Icons.sim_card_outlined, 'الشريحة', e.simLabel),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        Navigator.of(sheetContext).pop();
                        final ok = await _channel
                            .invokeMethod<bool>('dial', {'number': e.number});
                        if (ok != true && mounted) {
                          _snack('مش قادر أفتح شاشة الاتصال');
                        }
                      },
                      icon: const Icon(Icons.call),
                      label: const Text('اتصال'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: e.number));
                        if (sheetContext.mounted) {
                          Navigator.of(sheetContext).pop();
                        }
                        if (mounted) _snack('اتنسخ الرقم');
                      },
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('نسخ الرقم'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFF87171),
                  side: const BorderSide(color: Color(0xFF7F1D1D)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  _confirmDelete(e);
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('حذف من التطبيق بس'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 20, color: _textMuted),
          const SizedBox(width: 10),
          Text(label, style: const TextStyle(color: _textMuted)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(CallEntry e) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('حذف المكالمة من التطبيق؟'),
        content: Text(
          'هتتمسح من «سجل مكالماتي» بس، ومش هترجع تاني حتى لو لسه موجودة في سجل الهاتف '
          'والمزامنة اشتغلت.\n\n${e.displayName} • ${formatDateTime(e.dateTime)}',
          style: const TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('احذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _channel.invokeMethod('deleteCall', {'id': e.id});
      if (!mounted) return;
      setState(() {
        _calls.removeWhere((c) => c.id == e.id);
        if (_total > 0) _total--;
        if (e.type == typeOutgoing && _outgoingCount > 0) _outgoingCount--;
      });
      _snack('اتحذفت من التطبيق');
    } on PlatformException catch (err) {
      if (mounted) _snack(err.message ?? 'الحذف فشل');
    }
  }

  // ---------- Settings ----------

  Widget _buildSettings() {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإعدادات'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => setState(() => _showSettings = false),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _settingsSection('الحالة', [
            _statusTile(
              icon: Icons.history,
              title: 'إذن سجل المكالمات',
              ok: _hasCallLog,
              okText: 'مفعّل',
              badText: 'مش مفعّل',
              onTap: _hasCallLog ? null : _requestPermissions,
            ),
            _statusTile(
              icon: Icons.phone_in_talk,
              title: 'إذن حالة الهاتف',
              ok: _hasPhoneState,
              okText: 'مفعّل',
              badText: 'مش مفعّل',
              onTap: _hasPhoneState ? null : _requestPermissions,
            ),
            _statusTile(
              icon: Icons.battery_charging_full,
              title: 'البطارية',
              ok: _batteryUnrestricted,
              okText: 'غير مقيد',
              badText: 'مقيد — دوس للتعديل',
              onTap: _batteryUnrestricted
                  ? null
                  : () => _channel.invokeMethod('requestBatteryExemption'),
            ),
            ListTile(
              leading: const Icon(Icons.sync, color: _accent),
              title: const Text('المزامنة'),
              subtitle: Text(_lastSyncText,
                  style: const TextStyle(color: _textMuted)),
              trailing: _syncing
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_left, color: _textMuted),
              onTap: _syncing ? null : () => _sync(manual: true),
            ),
            ListTile(
              leading: const Icon(Icons.storage_outlined, color: _accent),
              title: const Text('المكالمات المحفوظة'),
              subtitle: Text('$_total مكالمة، منها $_outgoingCount صادرة',
                  style: const TextStyle(color: _textMuted)),
            ),
          ]),
          _settingsSection('نسخة احتياطية اختيارية', [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'التصدير والاستيراد اختياري وبقرارك أنت بس. التطبيق مش بيصدّر ولا بيرفع أي حاجة لوحده أبدًا — أنت اللي بتختار الملف والمكان.',
                style: TextStyle(color: _textMuted, height: 1.5),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined, color: _accent),
              title: const Text('تصدير السجل لملف'),
              subtitle: const Text('ملف JSON تختار مكانه بنفسك',
                  style: TextStyle(color: _textMuted)),
              onTap: _exportCalls,
            ),
            ListTile(
              leading: const Icon(Icons.download_outlined, color: _accent),
              title: const Text('استيراد من ملف'),
              subtitle: const Text('بيندمج مع المحفوظ من غير تكرار',
                  style: TextStyle(color: _textMuted)),
              onTap: _importCalls,
            ),
          ]),
          _settingsSection('الخصوصية', [
            SwitchListTile(
              secondary: const Icon(Icons.lock_outline, color: _accent),
              title: const Text('قفل التطبيق برقم سري'),
              subtitle: Text(
                _lockEnabled
                    ? 'مفعّل — هيطلب الرقم السري كل ما تفتح التطبيق'
                    : 'اختياري — حماية إضافية لسجلك',
                style: const TextStyle(color: _textMuted),
              ),
              value: _lockEnabled,
              activeThumbColor: _accent,
              onChanged: (v) => v ? _showSetPinDialog() : _showDisablePinDialog(),
            ),
          ]),
          _settingsSection('التحديث', [
            ListTile(
              leading: const Icon(Icons.info_outline, color: _accent),
              title: const Text('إصدار التطبيق'),
              subtitle: const Text(appVersion,
                  style: TextStyle(color: _textMuted)),
            ),
            if (_update != null)
              ListTile(
                leading: const Icon(Icons.system_update, color: _accent),
                title: Text('في تحديث جديد: ${_update!.version}'),
                subtitle: _updateProgress != null
                    ? Text('جاري التنزيل… ${(_updateProgress! * 100).round()}٪')
                    : const Text('دوس للتنزيل والتثبيت',
                        style: TextStyle(color: _textMuted)),
                onTap: _updateProgress != null
                    ? null
                    : () => _downloadUpdate(_update!),
              )
            else
              ListTile(
                leading: const Icon(Icons.refresh, color: _accent),
                title: const Text('التحقق من وجود تحديث'),
                subtitle: Text(_updateStatus ?? 'بيتحقق من GitHub Releases',
                    style: const TextStyle(color: _textMuted)),
                onTap: _manualUpdateCheck,
              ),
            if (_updateProgress != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _updateProgress),
            ],
          ]),
        ],
      ),
    );
  }

  Widget _settingsSection(String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: _textMuted,
              ),
            ),
          ),
          Card(
            child: Column(children: children),
          ),
        ],
      ),
    );
  }

  Widget _statusTile({
    required IconData icon,
    required String title,
    required bool ok,
    required String okText,
    required String badText,
    VoidCallback? onTap,
  }) {
    return ListTile(
      leading: Icon(icon, color: ok ? _accent : const Color(0xFFFBBF24)),
      title: Text(title),
      subtitle: Text(ok ? okText : badText,
          style: const TextStyle(color: _textMuted)),
      trailing: Icon(
        ok ? Icons.check_circle : Icons.error_outline,
        color: ok ? _accent : const Color(0xFFFBBF24),
      ),
      onTap: onTap,
    );
  }

  Future<void> _exportCalls() async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('exportCalls');
      if (!mounted || r == null || r['cancelled'] == true) return;
      final count = (r['count'] as num?)?.toInt() ?? 0;
      _snack('تم تصدير $count مكالمة في الملف اللي اخترته');
    } on PlatformException catch (e) {
      if (mounted) _snack(e.message ?? 'التصدير فشل');
    }
  }

  Future<void> _importCalls() async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('importCalls');
      if (!mounted || r == null || r['cancelled'] == true) return;
      final added = (r['added'] as num?)?.toInt() ?? 0;
      final skipped = (r['skipped'] as num?)?.toInt() ?? 0;
      await _refreshState();
      await _reloadCalls();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('تم الاستيراد'),
          content: Text(
            'اتضاف $added مكالمة جديدة، واتخطى $skipped كانت محفوظة أصلًا.',
            style: const TextStyle(height: 1.5),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('تمام'),
            ),
          ],
        ),
      );
    } on PlatformException catch (e) {
      if (mounted) _snack(e.message ?? 'الاستيراد فشل');
    }
  }

  // ---------- PIN dialogs ----------

  Future<void> _showSetPinDialog() async {
    final pinController = TextEditingController();
    final confirmController = TextEditingController();
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('تعيين رقم سري'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'اختار رقم سري من 4 لـ 6 أرقام. هتحتاجه كل ما تفتح التطبيق، '
                'فاحفظه كويس — مفيش طريقة لاسترجاعه.',
                style: TextStyle(color: _textMuted, height: 1.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: pinController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 6,
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  labelText: 'الرقم السري',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: confirmController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 6,
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  labelText: 'تأكيد الرقم السري',
                  counterText: '',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!,
                    style: const TextStyle(color: Color(0xFFF87171))),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final pin = pinController.text.trim();
                if (!isValidPin(pin)) {
                  setDialogState(
                      () => error = 'الرقم السري لازم يكون من 4 لـ 6 أرقام');
                  return;
                }
                if (pin != confirmController.text.trim()) {
                  setDialogState(() => error = 'الرقمين مش زي بعض');
                  return;
                }
                final ok = await _channel
                    .invokeMethod<bool>('setPin', {'pin': pin});
                if (ok == true && dialogContext.mounted) {
                  Navigator.of(dialogContext).pop(true);
                } else {
                  setDialogState(() => error = 'حفظ الرقم السري فشل، جرّب تاني');
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(() {
        _lockEnabled = true;
        _unlocked = true; // don't lock him out in this same session
      });
      _snack('اتفعّل قفل التطبيق');
    }
  }

  Future<void> _showDisablePinDialog() async {
    final pinController = TextEditingController();
    String? error;
    final disabled = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: _surface,
          title: const Text('إلغاء قفل التطبيق'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'اكتب الرقم السري الحالي عشان تلغي القفل.',
                style: TextStyle(color: _textMuted, height: 1.5),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: pinController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 6,
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  labelText: 'الرقم السري',
                  counterText: '',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!,
                    style: const TextStyle(color: Color(0xFFF87171))),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final ok = await _channel.invokeMethod<bool>(
                    'disablePin', {'pin': pinController.text.trim()});
                if (ok == true && dialogContext.mounted) {
                  Navigator.of(dialogContext).pop(true);
                } else {
                  setDialogState(() => error = 'الرقم السري غلط');
                }
              },
              child: const Text('إلغاء القفل'),
            ),
          ],
        ),
      ),
    );
    if (disabled == true && mounted) {
      setState(() => _lockEnabled = false);
      _snack('اتلغى قفل التطبيق');
    }
  }

  // ---------- Updates ----------

  Future<void> _manualUpdateCheck() async {
    setState(() => _updateStatus = 'جاري التحقق…');
    final check = await checkForUpdate();
    if (!mounted) return;
    setState(() {
      switch (check.status) {
        case UpdateCheckStatus.updateAvailable:
          _update = check.info;
          _updateStatus = 'في تحديث جديد: ${check.info!.version}';
        case UpdateCheckStatus.upToDate:
          _updateStatus = 'أنت على أحدث إصدار ($appVersion)';
        case UpdateCheckStatus.failed:
          _updateStatus = 'التحقق فشل — اتأكد من النت وجرّب تاني';
      }
    });
  }

  Future<void> _downloadUpdate(UpdateInfo update) async {
    setState(() => _updateProgress = 0);
    try {
      await downloadAndInstall(
        update,
        onProgress: (p) {
          if (mounted) setState(() => _updateProgress = p);
        },
      );
      if (mounted) {
        _snack('اتفتح المثبّت — أكّد التثبيت عشان التحديث يكمل');
      }
    } catch (e) {
      if (mounted) {
        _snack(e.toString().replaceAll('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _updateProgress = null);
    }
  }
}

/// Full-screen PIN entry shown on launch when the app lock is enabled.
class PinUnlockPage extends StatefulWidget {
  const PinUnlockPage({super.key, required this.onUnlocked});

  final VoidCallback onUnlocked;

  @override
  State<PinUnlockPage> createState() => _PinUnlockPageState();
}

class _PinUnlockPageState extends State<PinUnlockPage> {
  String _pin = '';
  String? _error;
  bool _checking = false;

  Future<void> _tryUnlock() async {
    if (_pin.length < 4 || _checking) return;
    setState(() => _checking = true);
    final ok = await _channel.invokeMethod<bool>('verifyPin', {'pin': _pin});
    if (!mounted) return;
    if (ok == true) {
      widget.onUnlocked();
    } else {
      setState(() {
        _checking = false;
        _pin = '';
        _error = 'الرقم السري غلط، جرّب تاني';
      });
    }
  }

  void _press(String digit) {
    if (_pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length == 6) _tryUnlock();
  }

  Widget _key(String label, VoidCallback? onTap, {IconData? icon}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        width: 72,
        height: 72,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: label.isEmpty && icon == null ? Colors.transparent : _surface,
          shape: BoxShape.circle,
          border: label.isEmpty && icon == null
              ? null
              : Border.all(color: const Color(0xFF243140)),
        ),
        child: icon != null
            ? Icon(icon, color: Colors.white)
            : Text(
                label,
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.bold),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircleAvatar(
                  radius: 36,
                  backgroundColor: _accent,
                  child: Icon(Icons.lock_outline, size: 36, color: Colors.white),
                ),
                const SizedBox(height: 18),
                const Text(
                  'سجل مكالماتي مقفول',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'اكتب الرقم السري عشان تفتح التطبيق',
                  style: TextStyle(color: _textMuted),
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < 6; i++)
                      Container(
                        width: 14,
                        height: 14,
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < _pin.length ? _accent : Colors.transparent,
                          border: Border.all(
                            color: i < _pin.length
                                ? _accent
                                : const Color(0xFF475569),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 22,
                  child: _error == null
                      ? null
                      : Text(_error!,
                          style: const TextStyle(color: Color(0xFFF87171))),
                ),
                const SizedBox(height: 10),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Column(
                    children: [
                      for (final row in [
                        ['1', '2', '3'],
                        ['4', '5', '6'],
                        ['7', '8', '9'],
                      ]) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (final d in row) ...[
                              _key(d, () => _press(d)),
                              const SizedBox(width: 18),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _key(
                            '',
                            _pin.isEmpty
                                ? null
                                : () => setState(() =>
                                    _pin = _pin.substring(0, _pin.length - 1)),
                            icon: Icons.backspace_outlined,
                          ),
                          const SizedBox(width: 18),
                          _key('0', () => _press('0')),
                          const SizedBox(width: 18),
                          _key(
                            '',
                            _pin.length >= 4 && !_checking ? _tryUnlock : null,
                            icon: Icons.check,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
