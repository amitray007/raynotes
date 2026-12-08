import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart' deferred as framework;

import 'app_localizations.dart';

Future<AppLocalizations> loadApp(Locale locale) => AppLocalizations.delegate.load(locale);

Future<MaterialLocalizations> loadMaterial(Locale locale) =>
    _loadFramework(locale, () => framework.GlobalMaterialLocalizations.delegate);

Future<CupertinoLocalizations> loadCupertino(Locale locale) =>
    _loadFramework(locale, () => framework.GlobalCupertinoLocalizations.delegate);

Future<WidgetsLocalizations> loadWidgets(Locale locale) =>
    _loadFramework(locale, () => framework.GlobalWidgetsLocalizations.delegate);

Future<T> _loadFramework<T>(Locale locale, LocalizationsDelegate<T> Function() resolve) async {
  await framework.loadLibrary();
  return resolve().load(locale);
}

Future<void> prepareLocale(Locale locale) async {
  await (framework.loadLibrary(), loadApp(locale)).wait;
}
