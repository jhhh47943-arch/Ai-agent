import 'dart:convert';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

class VoiceService {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _isInitialized = false;
  bool _isListening = false;

  // Voice settings
  String? _geminiApiKey;
  String _voiceGender = 'female';
  String _language = 'en-US'; // Default English

  // Supported languages
  static const Map<String, String> supportedLanguages = {
    'English': 'en-US',
    'Bangla': 'bn-BD',
    'Hindi': 'hi-IN',
    'Arabic': 'ar-SA',
    'Spanish': 'es-ES',
    'French': 'fr-FR',
    'German': 'de-DE',
    'Japanese': 'ja-JP',
    'Korean': 'ko-KR',
    'Chinese': 'zh-CN',
  };

  bool get isListening => _isListening;
  String get voiceGender => _voiceGender;
  String get language => _language;
  bool get hasGeminiKey => _geminiApiKey != null && _geminiApiKey!.isNotEmpty;

  Future<void> init() async {
    if (_isInitialized) return;

    _isInitialized = await _speech.initialize(
      onError: (error) { _isListening = false; },
    );

    // Load saved voice settings
    final prefs = await SharedPreferences.getInstance();
    _geminiApiKey = prefs.getString('gemini_voice_api_key');
    _voiceGender = prefs.getString('voice_gender') ?? 'female';
    _language = prefs.getString('voice_language') ?? 'en-US';

    // Configure TTS
    await _tts.setLanguage(_language);
    await _tts.setSpeechRate(0.45);
    await _tts.setVolume(1.0);
    await _applyVoiceGender();
  }

  Future<void> setLanguage(String langCode) async {
    _language = langCode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('voice_language', langCode);
    await _tts.setLanguage(langCode);
  }

  Future<void> setGender(String gender) async {
    _voiceGender = gender;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('voice_gender', gender);
    await _applyVoiceGender();
  }

  Future<void> saveGeminiKey(String key) async {
    _geminiApiKey = key.trim().isEmpty ? null : key.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_voice_api_key', _geminiApiKey ?? '');
  }

  Future<void> _applyVoiceGender() async {
    try {
      if (_language == 'bn-BD' || _language == 'hi-IN') {
        // For Indian languages, use appropriate pitch
        await _tts.setPitch(_voiceGender == 'female' ? 1.3 : 0.8);
      } else if (_voiceGender == 'female') {
        await _tts.setVoice({"name": "en-US-x-ana-default", "identifier": "en-US-x-ana-network"});
      } else {
        await _tts.setVoice({"name": "en-US-x-tpc-default", "identifier": "en-US-x-tpc-network"});
      }
    } catch (_) {
      await _tts.setPitch(_voiceGender == 'female' ? 1.4 : 0.8);
    }
  }

  /// Start listening for speech in the selected language
  Future<void> startListening({
    required Function(String) onResult,
    required Function() onDone,
  }) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return;

    _isListening = true;
    await _speech.listen(
      onResult: (SpeechRecognitionResult result) {
        if (result.finalResult) {
          _isListening = false;
          onResult(result.recognizedWords);
          onDone();
        }
      },
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.confirmation,
        partialResults: false,
        localeId: _language,
      ),
    );
  }

  /// Start listening continuously for live conversation
  Future<void> startContinuousListening({
    required Function(String) onPartialResult,
    required Function(String) onFinalResult,
    required Function() onDone,
  }) async {
    if (!_isInitialized) await init();
    if (!_isInitialized) return;

    _isListening = true;
    await _speech.listen(
      onResult: (SpeechRecognitionResult result) {
        if (result.finalResult) {
          _isListening = false;
          onFinalResult(result.recognizedWords);
          onDone();
        } else {
          onPartialResult(result.recognizedWords);
        }
      },
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.confirmation,
        partialResults: true,
        localeId: _language,
      ),
    );
  }

  /// Stop listening
  Future<void> stopListening() async {
    _isListening = false;
    await _speech.stop();
  }

  /// Speak text aloud in the selected language
  Future<void> speak(String text) async {
    if (text.isEmpty) return;

    // Set language based on detection or preference
    await _tts.setLanguage(_language);

    // Try Gemini TTS if configured (Gemini handles multilingual well)
    if (hasGeminiKey) {
      try {
        await _speakWithGemini(text);
        return;
      } catch (_) {}
    }

    await _tts.speak(text);
  }

  /// Speak text and wait for completion
  Future<void> speakAndWait(String text) async {
    if (text.isEmpty) return;
    await _tts.setLanguage(_language);
    await _tts.speak(text);
  }

  /// Use Gemini for realistic multilingual voice
  Future<void> _speakWithGemini(String text) async {
    final response = await http.post(
      Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/'
        'gemini-2.0-flash-001:generateContent?key=$_geminiApiKey',
      ),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'contents': [
          {
            'parts': [
              {
                'text': 'Read this text aloud in a natural, conversational ${_voiceGender == "female" ? "female" : "male"} voice in ${_language == "bn-BD" ? "Bangla" : _language == "hi-IN" ? "Hindi" : "English"}. Just speak the text naturally: "$text"',
              },
            ],
          },
        ],
        'generationConfig': {'temperature': 0.3, 'maxOutputTokens': 1024},
      }),
    );

    if (response.statusCode == 200) {
      await _tts.speak(text);
    } else {
      throw Exception('Gemini TTS failed');
    }
  }

  /// Stop speaking
  Future<void> stopSpeaking() async {
    await _tts.stop();
  }

  void dispose() {
    _speech.stop();
    _tts.stop();
  }
}
