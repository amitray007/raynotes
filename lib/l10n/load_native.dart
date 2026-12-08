import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_localizations.dart';
import 'app_localizations_ar.dart';
import 'app_localizations_de.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fi.dart';
import 'app_localizations_fil.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_id.dart';
import 'app_localizations_it.dart';
import 'app_localizations_ms.dart';
import 'app_localizations_pt.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_th.dart';
import 'app_localizations_tr.dart';
import 'app_localizations_uk.dart';
import 'app_localizations_vi.dart';

// Native builds ship these classes in the app snapshot.
Future<AppLocalizations> loadApp(Locale locale) => switch (locale.languageCode) {
  'ar' => SynchronousFuture(AppLocalizationsAr()),
  'de' => SynchronousFuture(AppLocalizationsDe()),
  'es' => SynchronousFuture(AppLocalizationsEs()),
  'fi' => SynchronousFuture(AppLocalizationsFi()),
  'fil' => SynchronousFuture(AppLocalizationsFil()),
  'fr' => SynchronousFuture(AppLocalizationsFr()),
  'id' => SynchronousFuture(AppLocalizationsId()),
  'it' => SynchronousFuture(AppLocalizationsIt()),
  'ms' => SynchronousFuture(AppLocalizationsMs()),
  'pt' => SynchronousFuture(AppLocalizationsPt()),
  'ru' => SynchronousFuture(AppLocalizationsRu()),
  'th' => SynchronousFuture(AppLocalizationsTh()),
  'tr' => SynchronousFuture(AppLocalizationsTr()),
  'uk' => SynchronousFuture(AppLocalizationsUk()),
  'vi' => SynchronousFuture(AppLocalizationsVi()),
  _ => AppLocalizations.delegate.load(locale),
};

Future<MaterialLocalizations> loadMaterial(Locale locale) =>
    GlobalMaterialLocalizations.delegate.load(locale);

Future<CupertinoLocalizations> loadCupertino(Locale locale) =>
    GlobalCupertinoLocalizations.delegate.load(locale);

Future<WidgetsLocalizations> loadWidgets(Locale locale) =>
    GlobalWidgetsLocalizations.delegate.load(locale);

Future<void> prepareLocale(Locale locale) async {}
