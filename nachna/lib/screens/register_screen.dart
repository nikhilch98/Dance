import 'package:flutter/material.dart';
import '../theme/nachna_theme.dart';
import './mobile_input_screen.dart';

class RegisterScreen extends StatelessWidget {
  const RegisterScreen({super.key});

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => const MobileInputScreen()),
      );
    });

    return const Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: NachnaCanvas(
        child: Center(
          child: CircularProgressIndicator(color: NachnaTheme.accent),
        ),
      ),
    );
  }
}
