import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Self-update from GitHub Releases. Owner/repo injected at build time:
/// flutter build apk --dart-define=UPDATE_OWNER=ahmedsamir7777
///   --dart-define=UPDATE_REPO=call-history-keeper --dart-define=APP_VERSION=1.0.0
const _owner = String.fromEnvironment('UPDATE_OWNER');
const _repo = String.fromEnvironment('UPDATE_REPO');
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

const _channel = MethodChannel('com.ahmed.call_history_keeper/updater');

class UpdateInfo {
  UpdateInfo(this.version, this.apkUrl);
  final String version;
  final String apkUrl;
}

enum UpdateCheckStatus { updateAvailable, upToDate, failed }

class UpdateCheck {
  UpdateCheck(this.status, [this.info]);
  final UpdateCheckStatus status;
  final UpdateInfo? info;
}

bool _isNewer(String latest, String current) {
  List<int> parse(String v) =>
      v.replaceAll('v', '').split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final a = parse(latest), b = parse(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Checks GitHub Releases for a newer version. A manual check must always
/// show its result, so failure is reported distinctly from "up to date".
Future<UpdateCheck> checkForUpdate() async {
  if (_owner.isEmpty || _repo.isEmpty) {
    return UpdateCheck(UpdateCheckStatus.failed);
  }
  final client = HttpClient();
  try {
    final req = await client.getUrl(
        Uri.parse('https://api.github.com/repos/$_owner/$_repo/releases/latest'));
    req.headers.set('Accept', 'application/vnd.github+json');
    req.headers.set('User-Agent', 'call-history-keeper');
    final res = await req.close();
    if (res.statusCode != 200) return UpdateCheck(UpdateCheckStatus.failed);
    final body = await res.transform(utf8.decoder).join();
    final json = jsonDecode(body) as Map<String, dynamic>;
    final tag = (json['tag_name'] as String? ?? '').replaceAll('v', '');
    if (!_isNewer(tag, appVersion)) return UpdateCheck(UpdateCheckStatus.upToDate);
    for (final asset in (json['assets'] as List? ?? [])) {
      final name = asset['name'] as String? ?? '';
      if (name.endsWith('.apk')) {
        return UpdateCheck(
          UpdateCheckStatus.updateAvailable,
          UpdateInfo(tag, asset['browser_download_url'] as String),
        );
      }
    }
    return UpdateCheck(UpdateCheckStatus.failed);
  } catch (_) {
    return UpdateCheck(UpdateCheckStatus.failed);
  } finally {
    client.close();
  }
}

/// Downloads the APK (with progress) and opens the Android installer.
/// The user confirms the install once; first time Android asks to allow
/// installs from this app.
Future<void> downloadAndInstall(UpdateInfo update,
    {void Function(double progress)? onProgress}) async {
  final canInstall = await _channel.invokeMethod<bool>('canInstall') ?? false;
  if (!canInstall) {
    await _channel.invokeMethod('openInstallSettings');
    throw Exception(
        'فعّل إذن تثبيت التطبيقات للتطبيق ده من الشاشة اللي فتحت، وبعدين ارجع دوس حدّث تاني.');
  }
  final dir = await _channel.invokeMethod<String>('cacheDir');
  final file = File('$dir/update-${update.version}.apk');
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(update.apkUrl));
    final res = await req.close();
    if (res.statusCode != 200) {
      throw Exception('تنزيل التحديث فشل (كود ${res.statusCode}). جرّب تاني.');
    }
    final total = res.contentLength;
    var received = 0;
    final sink = file.openWrite();
    await for (final chunk in res) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) onProgress?.call(received / total);
    }
    await sink.close();
  } finally {
    client.close();
  }
  await _channel.invokeMethod('installApk', {'path': file.path});
}
