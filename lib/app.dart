import 'package:flutter/material.dart';

import 'features/root_page.dart';

void main() {
  runApp(const AccompanyApp());
}

class AccompanyApp extends StatelessWidget {
  const AccompanyApp({super.key});

  static const _seed = Color(0xFFE96A8B);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '陪伴',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: _seed),
        scaffoldBackgroundColor: const Color(0xFFFDF8F9),
        appBarTheme: const AppBarTheme(centerTitle: true, backgroundColor: Colors.transparent),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: _seed, brightness: Brightness.dark),
      ),
      home: const RootPage(),
    );
  }
}