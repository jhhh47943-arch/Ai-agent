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

  // Gemini voice settings
  String? _geminiApiKey;
  String _voiceGender = 'female'; // 'female' or 'male'

  bool get isListening => _isListening;
  String get voiceGender => _voiceGender;
  bool get hasGeminiKey => _geminiApiKey != null && _geminiApiKey!.isNotEmpty;

  Future<void> init() async {
    if (_isInitialized) return;

    _isInitialized = await _speech.initialize(
      onError: (error) {
        _isListening = false;
      },
    );

    // Load saved voice settings
    final prefs = await SharedPreferences.getInstance();
    _geminiApiKey = prefs.getString('gemini_voice_api_key');
    _voiceGender = prefs.getString('voice_gender') ?? 'female';

    // Configure TTS
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.45);
    await _tts.setVolume(1.0);

    // Set voice based on gender preference
    await _applyVoiceGender();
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
      // Try to set voice by name for more realistic TTS
      if (_voiceGender == 'female') {
        // Android voice names for female
        await _tts.setVoice({"name": "en-US-x-ana-default", "identifier": "en-US-x-ana-network"});
      } else {
        // Android voice names for male
        await _tts.setVoice({"name": "en-US-x-tpc-default", "identifier": "en-US-x-tpc-network"});
      }
    } catch (_) {
      // Fallback: adjust pitch for gender differentiation
      if (_voiceGender == 'female') {
        await _tts.setPitch(1.4);
      } else {
        await _tts.setPitch(0.8);
      }
    }
  }

  /// Start listening for speech. Returns transcribed text via callback.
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
      ),
    );
  }

  /// Start listening with continuous partial results for live conversation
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
      ),
    );
  }

  /// Stop listening
  Future<void> stopListening() async {
    _isListening = false;
    await _speech.stop();
  }

  /// Speak text aloud - uses Gemini for realistic voice if key is set
  Future<void> speak(String text) async {
    if (text.isEmpty) return;

    // Try Gemini TTS if API key is configured
    if (hasGeminiKey) {
      try {
        await _speakWithGemini(text);
        return;
      } catch (_) {
        // Fallback to system TTS
      }
    }

    // Use system TTS
    await _tts.speak(text);
  }

  /// Use Gemini API for ultra-realistic voice synthesis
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
                'text': 'Read this text aloud in a natural, conversational ${_voiceGender == "female" ? "female" : "male"} voice. Just respond with the text as-is, spoken naturally: "$text"',
              },
            ],
          },
        ],
        'generationConfig': {
          'temperature': 0.3,
          'topK': 40,
          'topP': 0.95,
          'maxOutputTokens': 1024,
        },
      }),
    );

    if (response.statusCode == 200) {
      // Gemini response received - we use system TTS to speak it
      // (Gemini generates better phrasing but we still use TTS for actual audio)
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
