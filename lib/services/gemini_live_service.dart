import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/persona.dart';

/// Lifecycle states surfaced to the UI by [GeminiLiveService].
enum LiveVoiceStatus {
  idle,
  connecting,
  connected,
  listening,
  speaking,
  error,
}

/// Result of a function call executed on the Dart side.
typedef ToolResult = Map<String, dynamic>;

/// Callback invoked when the live model requests a tool execution.
/// The returned map is sent back to Gemini as the tool response.
typedef ToolHandler = Future<ToolResult> Function(String name, Map<String, dynamic> args);

/// Realtime bidirectional voice engine backed by the Gemini Live API
/// (WebSockets over `BidiGenerateContent`).
///
/// Responsibilities:
///  - Stream the microphone (PCM16 @ 16 kHz mono) to the model.
///  - Stream the model's audio (PCM16 @ 24 kHz mono) to the native
///    AudioTrack player.
///  - Inject the selected [Persona] prompt + voice.
///  - Forward function calls (e.g. `executeAgentTask`, `makePhoneCall`) to
///    [onToolCall] so the app's existing agent pipeline can run them, then
///    relay the result back to Gemini so it can speak the outcome.
class GeminiLiveService {
  static const MethodChannel _audioChannel =
      MethodChannel('com.orailnoor.strangeragent/audio');

  static const int _micSampleRate = 16000;
  static const int _playbackSampleRate = 24000;

  /// Primary live model from the product spec. If the account does not expose
  /// it yet, the service falls back through the list automatically.
  static const List<String> fallbackModels = [
    'gemini-3.1-flash-live-preview',
    'gemini-2.5-flash-live-preview',
    'gemini-live-2.5-flash-preview',
    'gemini-2.0-flash-live-preview',
  ];

  final AudioRecorder _recorder = AudioRecorder();
  WebSocketChannel? _channel;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<dynamic>? _wsSub;
  Completer<bool>? _setupResult;

  String _apiKey = '';
  Persona _persona = Persona.all.first;
  String _model = fallbackModels.first;
  double _temperature = 0.8;
  bool _subtitlesEnabled = true;

  LiveVoiceStatus _status = LiveVoiceStatus.idle;
  bool _setupComplete = false;
  bool _stopping = false;
  int _modelIndex = 0;
  final List<String> _pendingToolCalls = [];

  // Public surface
  ToolHandler? onToolCall;
  void Function(String text)? onSubtitle;
  void Function(String emotion, String imageUrl)? onAnimationUpdate;
  void Function(LiveVoiceStatus status)? onStatusChanged;
  void Function(String message)? onInfo;
  void Function(String error)? onError;

  LiveVoiceStatus get status => _status;
  bool get isActive => _channel != null;
  Persona get persona => _persona;

  void setSubtitlesEnabled(bool enabled) => _subtitlesEnabled = enabled;

  void _setStatus(LiveVoiceStatus value) {
    _status = value;
    onStatusChanged?.call(value);
  }

  /// Builds the full function declaration list that is passed to Gemini.
  static List<Map<String, dynamic>> buildFunctionDeclarations() {
    return [
      {
        'name': 'executeAgentTask',
        'description':
            'Execute any task on Abhijit\'s Android phone through the agent '
            'pipeline: open apps, search the web/YouTube, send messages, set '
            'alarms, control volume/brightness, read the screen, or run any '
            'multi-step automation. Pass a clear, complete description of the goal.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'goal': {
              'type': 'STRING',
              'description': 'Clear description of the full task to perform.',
            },
          },
          'required': ['goal'],
        },
      },
      {
        'name': 'makePhoneCall',
        'description':
            'Initiate an outbound phone call to a given phone number or contact.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'phoneNumber': {
              'type': 'STRING',
              'description': 'The exact phone number to call.',
            },
            'contactName': {
              'type': 'STRING',
              'description': 'Optional contact name instead of a number.',
            },
          },
          'required': ['phoneNumber'],
        },
      },
      {
        'name': 'executeBrowserAction',
        'description':
            'Open a browser or media action by voice: Google search, YouTube '
            'search, Spotify, Reels or Shorts.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'action': {
              'type': 'STRING',
              'enum': [
                'google_search',
                'youtube_search',
                'spotify_search',
                'reels',
                'shorts',
                'open_url',
              ],
              'description': 'Which kind of browser action to perform.',
            },
            'query': {
              'type': 'STRING',
              'description': 'Search query for search-style actions.',
            },
            'url': {
              'type': 'STRING',
              'description': 'Direct URL when action is open_url.',
            },
          },
          'required': ['action'],
        },
      },
      {
        'name': 'updateLiveBoard',
        'description':
            'Show a slide, key point, image or diagram on the live board while '
            'teaching or explaining. One concept per call.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'action': {
              'type': 'STRING',
              'enum': ['add', 'clear'],
              'description': 'add a slide or clear the board.',
            },
            'contentType': {
              'type': 'STRING',
              'enum': ['text', 'image'],
              'description': 'Whether the slide is text or an image/diagram.',
            },
            'content': {
              'type': 'STRING',
              'description': 'The slide text / key points.',
            },
            'imageKeywords': {
              'type': 'STRING',
              'description': 'Descriptive keywords for image/diagram slides.',
            },
          },
          'required': ['action', 'contentType', 'content'],
        },
      },
      {
        'name': 'startStudyTool',
        'description': 'Start a study tool: quiz, flashcards or summary.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'tool': {
              'type': 'STRING',
              'enum': ['quiz', 'flashcards', 'summary'],
            },
            'topic': {'type': 'STRING'},
          },
          'required': ['tool', 'topic'],
        },
      },
      {
        'name': 'toggleSubtitles',
        'description': 'Turn live subtitles on or off.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'enabled': {
              'type': 'BOOLEAN',
              'description': 'true to show subtitles, false to hide.',
            },
          },
          'required': ['enabled'],
        },
      },
      {
        'name': 'updateAnimationMetadata',
        'description':
            'Update the virtual partner\'s visual image and facial expression '
            'in real time.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'imageUrl': {
              'type': 'STRING',
              'description': 'The URL of the image to show.',
            },
            'emotion': {
              'type': 'STRING',
              'description': 'Current emotional expression (happy, thinking, ...).',
            },
          },
          'required': ['imageUrl', 'emotion'],
        },
      },
    ];
  }

  Future<void> start({
    required String apiKey,
    required Persona persona,
    String? model,
    double temperature = 0.8,
    bool subtitlesEnabled = true,
  }) async {
    // Clean up any stale session before (re)starting.
    if (_channel != null) {
      await _closeChannel();
      await _micSub?.cancel();
      _micSub = null;
      try {
        await _recorder.stop();
      } catch (_) {}
    }

    _stopping = false;
    _apiKey = apiKey.trim();
    _persona = persona;
    _model = (model != null && model.trim().isNotEmpty) ? model.trim() : fallbackModels.first;
    _temperature = temperature;
    _subtitlesEnabled = subtitlesEnabled;
    _modelIndex = 0;
    _setupComplete = false;

    if (_apiKey.isEmpty) {
      throw ArgumentError('Gemini Live API key is required.');
    }

    // Start the 24 kHz playback player before the model starts talking.
    await _startPlayback();

    _setStatus(LiveVoiceStatus.connecting);
    onInfo?.call('Connecting to ${_persona.name}...');

    await _tryConnectWithFallback();

    _setStatus(LiveVoiceStatus.listening);
    _setupComplete = true;
    onInfo?.call('Live voice connected with ${_persona.name}');

    await _startMicrophone();
  }

  Future<void> _tryConnectWithFallback() async {
    while (_modelIndex < fallbackModels.length) {
      final candidate =
          _modelIndex == 0 ? _model : fallbackModels[_modelIndex];
      _modelIndex++;
      developer.log('Connecting live voice with model: $candidate',
          name: 'GeminiLive');
      try {
        await _connectWebSocket(candidate);
        await _sendSetup(candidate);
        final complete = await _waitForSetup();
        if (complete) return;
      } catch (e) {
        developer.log('Live model $candidate failed: $e', name: 'GeminiLive');
        await _closeChannel();
      }
      if (_stopping) return;
    }
    _setStatus(LiveVoiceStatus.error);
    throw Exception(
        'Could not start a live voice session. Check your Gemini API key and '
        'that a live-preview model is enabled for your account.');
  }

  Future<void> _connectWebSocket(String model) async {
    final uri = Uri.parse(
      'wss://generativelanguage.googleapis.com/ws/'
      'google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent'
      '?key=$_apiKey',
    );
    final channel = WebSocketChannel.connect(uri);
    _channel = channel;
    _wsSub = channel.stream.listen(
      _handleServerMessage,
      onError: (Object e) {
        developer.log('Live WS error: $e', name: 'GeminiLive');
        // Fail the setup wait so the fallback loop can try the next model.
        final completer = _setupResult;
        _setupResult = null;
        if (completer != null && !completer.isCompleted) {
          completer.complete(false);
        }
        if (!_stopping && _setupComplete) {
          _setStatus(LiveVoiceStatus.error);
          onError?.call('Live connection error. $e');
        }
      },
      onDone: () {
        developer.log('Live WS closed', name: 'GeminiLive');
        if (!_stopping && _setupComplete) {
          _setStatus(LiveVoiceStatus.idle);
        }
      },
    );
  }

  Future<void> _sendSetup(String model) async {
    final message = jsonEncode({
      'setup': {
        'model': 'models/$model',
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'temperature': _temperature,
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {'voiceName': _persona.voice},
            },
          },
        },
        'systemInstruction': {
          'parts': [
            {'text': _persona.systemPrompt},
          ],
        },
        'tools': [
          {'functionDeclarations': buildFunctionDeclarations()},
        ],
      },
    });
    _channel?.sink.add(message);
  }

  Future<bool> _waitForSetup() {
    final completer = Completer<bool>();
    _setupResult = completer;
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => false,
    );
  }

  // ─── Server message handling ───────────────────────────────────

  void _handleServerMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final msg = jsonDecode(raw) as Map<String, dynamic>;

      if (msg.containsKey('setupComplete')) {
        _setupComplete = true;
        final completer = _setupResult;
        _setupResult = null;
        if (completer != null && !completer.isCompleted) {
          completer.complete(true);
        }
        return;
      }

      if (msg.containsKey('serverContent')) {
        _handleServerContent(msg['serverContent'] as Map<String, dynamic>);
        return;
      }

      if (msg.containsKey('toolCallCancellations')) {
        final ids = (msg['toolCallCancellations']['ids'] as List? ?? [])
            .map((e) => e.toString())
            .toList();
        _pendingToolCalls.removeWhere(ids.contains);
        return;
      }

      if (msg.containsKey('goAway')) {
        developer.log('Live session goAway received', name: 'GeminiLive');
        return;
      }

      if (msg.containsKey('error')) {
        final error = msg['error'] as Map<String, dynamic>?;
        developer.log('Live API error: $msg', name: 'GeminiLive');
        final completer = _setupResult;
        _setupResult = null;
        if (completer != null && !completer.isCompleted) {
          completer.complete(false);
        }
        throw Exception(error?['message'] ?? 'Unknown live API error');
      }
    } catch (e) {
      developer.log('Live message parse error: $e', name: 'GeminiLive');
      // Only surface errors after the session is up; during setup the
      // fallback loop deals with failures silently.
      if (!_stopping && _setupComplete) {
        _setStatus(LiveVoiceStatus.error);
        onError?.call('Live session error: ${e.toString().replaceFirst('Exception: ', '')}');
      }
    }
  }

  void _handleServerContent(Map<String, dynamic> content) {
    // An interrupt means the user started talking over the model.
    final interrupts = content['interrupts'] as List?;
    if (interrupts != null && interrupts.isNotEmpty) {
      _flushPlayback();
      _setStatus(LiveVoiceStatus.listening);
    }

    final modelTurn = content['modelTurn'] as Map<String, dynamic>?;
    if (modelTurn == null) return;

    final parts = modelTurn['parts'] as List? ?? [];
    for (final part in parts) {
      if (part is! Map<String, dynamic>) continue;

      final inline = part['inlineData'] as Map<String, dynamic>?;
      if (inline != null) {
        final mime = (inline['mimeType'] as String?) ?? '';
        final b64 = (inline['data'] as String?) ?? '';
        if (b64.isNotEmpty && mime.contains('pcm')) {
          _feedPlayback(base64Decode(b64));
          _setStatus(LiveVoiceStatus.speaking);
        }
        continue;
      }

      final text = part['text'] as String?;
      if (text != null && text.isNotEmpty) {
        if (_subtitlesEnabled) onSubtitle?.call(text);
        continue;
      }

      final functionCall = part['functionCall'] as Map<String, dynamic>?;
      if (functionCall != null) {
        _handleFunctionCall(functionCall);
      }
    }

    if (content['turnComplete'] == true) {
      _setStatus(LiveVoiceStatus.listening);
    }
  }

  Future<void> _handleFunctionCall(Map<String, dynamic> functionCall) async {
    final id = (functionCall['id'] as String?) ?? '';
    final name = (functionCall['name'] as String?) ?? '';
    final args = (functionCall['args'] as Map<String, dynamic>?) ?? {};

    if (id.isEmpty || name.isEmpty) return;
    _pendingToolCalls.add(id);
    _setStatus(LiveVoiceStatus.speaking);

    developer.log('Live function call: $name $args', name: 'GeminiLive');

    ToolResult result;
    try {
      if (onToolCall != null) {
        result = await onToolCall!(name, args);
      } else {
        result = {'result': 'Tool is not available in this context.'};
      }
    } catch (e) {
      result = {'result': 'Tool failed: ${e.toString()}'};
    }

    if (_stopping || _channel == null) return;
    _pendingToolCalls.remove(id);
    _channel?.sink.add(jsonEncode({
      'toolResponse': {
        'functionResponses': [
          {'id': id, 'name': name, 'response': result},
        ],
      },
    }));
  }

  // ─── Microphone ────────────────────────────────────────────────

  Future<void> _startMicrophone() async {
    if (!await _recorder.hasPermission()) {
      _setStatus(LiveVoiceStatus.error);
      onError?.call('Microphone permission is required for live voice.');
      return;
    }

    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _micSampleRate,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
      ),
    );

    _micSub = stream.listen(
      (chunk) {
        if (_channel != null && _setupComplete && chunk.isNotEmpty) {
          _channel!.sink.add(jsonEncode({
            'realtimeInput': {
              'mediaChunks': [
                {
                  'mimeType': 'audio/pcm;rate=$_micSampleRate',
                  'data': base64Encode(chunk),
                },
              ],
            },
          }));
        }
      },
      onError: (Object e) {
        developer.log('Mic stream error: $e', name: 'GeminiLive');
      },
      onDone: () {
        developer.log('Mic stream ended', name: 'GeminiLive');
      },
    );
  }

  // ─── Client → model text ───────────────────────────────────────

  Future<void> sendTextMessage(String text) async {
    if (_channel == null || text.trim().isEmpty) return;
    _channel!.sink.add(jsonEncode({
      'clientContent': {
        'turns': [
          {
            'role': 'user',
            'parts': [
              {'text': text.trim()},
            ],
          },
        ],
        'turnComplete': true,
      },
    }));
  }

  /// Aborts the current model turn (used by the stop button).
  void interrupt() {
    if (_channel == null) return;
    _flushPlayback();
    _channel!.sink.add(jsonEncode({
      'clientContent': {
        'turns': [],
        'turnComplete': true,
      },
    }));
    _setStatus(LiveVoiceStatus.listening);
  }

  // ─── Native PCM playback ───────────────────────────────────────

  Future<void> _startPlayback() async {
    await _audioChannel.invokeMethod('startPlayback', {
      'sampleRate': _playbackSampleRate,
      'numChannels': 1,
    });
  }

  void _feedPlayback(Uint8List data) {
    if (data.isEmpty) return;
    unawaited(
      _audioChannel
          .invokeMethod('feedChunk', {'data': data})
          .catchError((Object _) {}),
    );
  }

  void _flushPlayback() {
    unawaited(
      _audioChannel
          .invokeMethod('flushPlayback')
          .catchError((Object _) {}),
    );
  }

  Future<void> _stopPlayback() async {
    try {
      await _audioChannel.invokeMethod('stopPlayback');
    } catch (_) {}
  }

  // ─── Lifecycle ─────────────────────────────────────────────────

  Future<void> stop() async {
    _stopping = true;
    final completer = _setupResult;
    _setupResult = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }

    await _micSub?.cancel();
    _micSub = null;
    try {
      await _recorder.stop();
    } catch (_) {}

    await _closeChannel();

    await _stopPlayback();
    _setStatus(LiveVoiceStatus.idle);
    onInfo?.call('Live voice session ended.');
  }

  Future<void> _closeChannel() async {
    final sub = _wsSub;
    _wsSub = null;
    await sub?.cancel();
    final channel = _channel;
    _channel = null;
    if (channel != null) {
      try {
        await channel.sink.close();
      } catch (_) {}
    }
    _setupComplete = false;
  }
}
