import 'package:flutter/material.dart';
import 'screens/welcome/welcome_screen.dart';

class SmartFridgeApp extends StatelessWidget {
    const SmartFridgeApp({super.key});

    @override
    Widget build(BuildContext context) {
        return MaterialApp(
            debugShowCheckedModeBanner: false,
            title: 'Smart Fridge',
            theme: ThemeData(
                colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
                useMaterial3: true,
            ),
            home: const WelcomeScreen(),
        );
    }
}