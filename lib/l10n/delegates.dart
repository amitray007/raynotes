import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
import 'package:flutter/material.dart';

import 'load_native.dart' if (dart.library.js_interop) 'load_web.dart' as platform;

import 'strings.dart';

final localizationsDelegates = <LocalizationsDelegate<dynamic>>[
  const _AppDelegate(),
  const _FrameworkDelegate<MaterialLocalizations>(platform.loadMaterial),
  const _FrameworkDelegate<CupertinoLocalizations>(platform.loadCupertino),
  const _FrameworkDelegate<WidgetsLocalizations>(platform.loadWidgets),
];

/// Download the selected language before publishing a live preference change.
/// When Flutter sees the new locale, its delegates can load from memory.
Future<void> prepareLocale(Locale? locale) async {
  if (!kIsWeb) return;
  final resolved =
      locale ??
      basicLocaleListResolution(
        WidgetsBinding.instance.platformDispatcher.locales,
        AppLocalizations.supportedLocales,
      );
  if (resolved.languageCode == 'en') return;
  await platform.prepareLocale(resolved);
}

class _AppDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppDelegate();

  @override
  bool isSupported(Locale locale) => AppLocalizations.delegate.isSupported(locale);

  @override
  Future<AppLocalizations> load(Locale locale) =>
      locale.languageCode == 'en' ? SynchronousFuture(englishStrings) : platform.loadApp(locale);

  @override
  bool shouldReload(_AppDelegate old) => false;
}

/// MaterialApp supplies the built-in English delegates. Load Flutter's full
/// translations, date data and text directions when another locale is selected.
class _FrameworkDelegate<T> extends LocalizationsDelegate<T> {
  const _FrameworkDelegate(this._resolve);

  final Future<T> Function(Locale) _resolve;

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode != 'en' && AppLocalizations.delegate.isSupported(locale);

  @override
  Future<T> load(Locale locale) => _resolve(locale);

  @override
  bool shouldReload(_FrameworkDelegate<T> old) => false;
}
