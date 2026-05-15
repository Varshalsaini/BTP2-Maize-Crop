import 'package:flutter/foundation.dart';

class Globals {
  static String username = "";
  
  // This logic automatically chooses the right URL
  static String get serverUrl {
    // 1. If running on Web or Windows App -> use localhost
    if (kIsWeb || defaultTargetPlatform == TargetPlatform.windows) {
      return "http://127.0.0.1:8000";
    }
    
    // 2. If running on Android (Phone) -> use your Computer's Wi-Fi IP
    // I found this IP from your system: 172.22.6.105
    return "http://172.26.14.191:8000"; 
  }
}
