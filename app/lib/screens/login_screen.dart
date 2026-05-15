import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../globals.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _userController = TextEditingController();
  final TextEditingController _passController = TextEditingController();
  bool _isLoading = false;

  Future<void> _handleLogin() async {
    setState(() {
      _isLoading = true;
    });

    final username = _userController.text.trim();
    final password = _passController.text.trim();

    if (username.isEmpty || password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter username and password')),
      );
      setState(() {
        _isLoading = false;
      });
      return;
    }

    // Try to register first, if fails, try login (or logic as per user requirement "Login new user")
    // For simplicity, we'll try to register. If 400 (already exists), we try to login.
    
    try {
      final regUrl = Uri.parse('${Globals.serverUrl}/register');
      final regResponse = await http.post(
        regUrl,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"username": username, "password": password}),
      );

      bool loginNeeded = false;
      if (regResponse.statusCode == 200) {
        // Registered successfully
        loginNeeded = true; 
      } else if (regResponse.statusCode == 400) {
        // User maybe already exists
         loginNeeded = true;
      } else {
         throw Exception("Registration failed: ${regResponse.body}");
      }

      if (loginNeeded) {
        final loginUrl = Uri.parse('${Globals.serverUrl}/login');
        final loginResponse = await http.post(
          loginUrl,
          headers: {"Content-Type": "application/json"},
          body: jsonEncode({"username": username, "password": password}),
        );
        
        if (loginResponse.statusCode == 200) {
           Globals.username = username;
           if (mounted) {
             Navigator.pushReplacementNamed(context, '/home');
           }
        } else {
           throw Exception("Login failed: ${loginResponse.body}");
        }
      }

    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("BTP Login")),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            TextField(
              controller: _userController,
              decoration: const InputDecoration(labelText: "Username"),
            ),
            TextField(
              controller: _passController,
              decoration: const InputDecoration(labelText: "Password"),
              obscureText: true,
            ),
            const SizedBox(height: 20),
            _isLoading
                ? const CircularProgressIndicator()
                : ElevatedButton(
                    onPressed: _handleLogin,
                    child: const Text("Login / Register"),
                  ),
          ],
        ),
      ),
    );
  }
}
