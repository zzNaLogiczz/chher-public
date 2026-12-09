import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'update_platform.dart';

class TrollStoreUpdatePlatform extends ChannelUpdatePlatform {
  static const _channel = MethodChannel('chh/update');
  static final _installer = Uri(scheme: 'apple-magnifier', host: 'install');

  final Future<bool> Function(Uri) _canLaunch;
  final Future<bool> Function(Uri) _launch;

  TrollStoreUpdatePlatform({
    Future<bool> Function(Uri)? canLaunch,
    Future<bool> Function(Uri)? launch,
  }) : _canLaunch = canLaunch ?? canLaunchUrl,
       _launch = launch ?? _launchExternally,
       super(listenForInstallStatus: false);

  static Future<bool> _launchExternally(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  @override
  Future<bool> canInstall() async {
    if (!await _canLaunch(_installer)) return false;
    // Magnifier also uses this scheme. Check that TrollStore manages this app.
    return await _channel.invokeMethod<bool>('isTrollStoreManaged') ?? false;
  }

  Future<bool> installIpa(Uri ipaUrl) =>
      _launch(_installer.replace(queryParameters: {'url': '$ipaUrl'}));
}
