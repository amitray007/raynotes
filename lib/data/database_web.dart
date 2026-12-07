import 'package:sembast_web/sembast_web.dart';

Future<Database> openNotesDatabase() => databaseFactoryWeb.openDatabase('raynotes');
