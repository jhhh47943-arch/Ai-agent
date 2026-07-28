import 'dart:convert';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

class VoicePersonality {
  final String name;
  final String gender;
  final double pitch;
  final double speechRate;

  const VoicePersonality({
    required this.name,
    required this.gender,
    required this.pitch,
    required this.speechRate,
  });

  static const VoicePersonality alex = VoicePersonality(
    name: 'Alex',
    gender: 'male',
    pitch: 1.2,
    speechRate: 0.52,
  );

  static const VoicePersonality sarah = VoicePersonality(
    name: 'Sarah',
    gender: 'female',
    pitch: 1.7,
    speechRate: 0.48,
  );

  static const List<VoicePersonality> all = [alex, sarah];
}

class GeminiVoiceService {
  final FlutterTts _tts = FlutterTts();
  bool _isInitialized = false;
  String _geminiApiKey = '';
  VoicePersonality _personality = VoicePersonality.sarah;
  bool _useGemini = false;

  static const String _geminiUrl =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent';

  String get personalityName => _personality.name;
  String get personalityGender => _personality.gender;
  bool get isGeminiConfigured => _useGemini && _geminiApiKey.isNotEmpty;
  VoicePersonality get personality => _personality;

  Future<void> init() async {
    if (_isInitialized) return;
    final prefs = await SharedPreferences.getInstance();
    _geminiApiKey = prefs.getString('gemini_api_key') ?? '';
    _useGemini = prefs.getBool('use_gemini_voice') ?? false;

    final personalityName = prefs.getString('voice_personality') ?? 'Sarah';
    _personality = VoicePersonality.all.firstWhere(
      (p) => p.name == personalityName,
      orElse: () => VoicePersonality.sarah,
    );

    await _tts.setLanguage('en-US');
    await _tts.setVolume(1.0);
    await _applyPersonalitySettings();
    _isInitialized = true;
  }

  Future<void> _applyPersonalitySettings() async {
    await _tts.setPitch(_personality.pitch);
    await _tts.setSpeechRate(_personality.speechRate);
  }

  Future<void> setPersonality(VoicePersonality personality) async {
    _personality = personality;
    await _applyPersonalitySettings();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('voice_personality', personality.name);
  }

  Future<void> saveGeminiKey(String apiKey) async {
    _geminiApiKey = apiKey.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_api_key', _geminiApiKey);
  }

  Future<void> setUseGemini(bool use) async {
    _useGemini = use;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('use_gemini_voice', use);
  }

  Future<MapEntry<String, String>> generateEmotionalResponse(
    String userMessage,
    String context,
  ) async {
    if (!isGeminiConfigured) {
      return MapEntry(context, 'neutral');
    }

    try {
      final prompt = '''You are ${_personality.name}, a ${_personality.gender} AI assistant with a warm, human-like personality. 

Given the user's message and your response context, rewrite your response to sound more human and natural. Add appropriate emotional expression. Keep it short and conversational.

User message: $userMessage
Your response: $context

Respond in JSON format:
{"text": "your human-like rewritten response", "emotion": "happy|sad|excited|calm|neutral|concerned|playful"}

Make the response sound like a real ${_personality.gender} human talking, with natural phrasing, occasional filler words, and genuine emotion. Keep it under 2 sentences.''';

      final response = await http.post(
        Uri.parse('$_geminiUrl?key=$_geminiApiKey'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [
            {
              'parts': [{'text': prompt}],
            },
          ],
          'generationConfig': {
            'temperature': 0.9,
            'maxOutputTokens': 200,
          },
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final text = data['candidates']?[0]?['content']?['parts']?[0]?['text'] ?? '';
        try {
          final json = jsonDecode(text.replaceAll('```json', '').replaceAll('```', '').trim());
          return MapEntry(
            json['text']?.toString() ?? context,
            json['emotion']?.toString() ?? 'neutral',
          );
        } catch (_) {
          return MapEntry(text.isNotEmpty ? text : context, 'neutral');
        }
      }
    } catch (_) {}

    return MapEntry(context, 'neutral');
  }

  Future<String> speakWithEmotion(
    String text, {
    String emotion = 'neutral',
  }) async {
    if (text.isEmpty) return '';

    if (isGeminiConfigured) {
      await _tts.setPitch(_getEmotionPitch(emotion));
      await _tts.setSpeechRate(_getEmotionRate(emotion));
      await _tts.speak(text);
      await _applyPersonalitySettings();
    } else {
      await _tts.speak(text);
    }

    return text;
  }

  double _getEmotionPitch(String emotion) {
    final base = _personality.pitch;
    switch (emotion) {
      case 'happy':
      case 'excited':
        return base + 0.15;
      case 'sad':
        return base - 0.15;
      case 'playful':
        return base + 0.1;
      case 'concerned':
        return base - 0.05;
      default:
        return base;
    }
  }

  double _getEmotionRate(String emotion) {
    final base = _personality.speechRate;
    switch (emotion) {
      case 'excited':
      case 'playful':
        return base + 0.05;
      case 'sad':
      case 'calm':
        return base - 0.03;
      default:
        return base;
    }
  }

  Future<void> stopSpeaking() async {
    await _tts.stop();
  }

  void dispose() {
    _tts.stop();
  }
}
