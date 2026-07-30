import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:developer';
import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:android_intent_plus/android_intent.dart';
import 'package:android_intent_plus/flag.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'services/ai_service.dart';
import 'services/task_executor.dart';
import 'services/screen_automation_service.dart';
import 'services/app_launcher_service.dart';
import 'services/shizuku_service.dart';
import 'services/chat_history_service.dart';
import 'models/chat_message.dart';
import 'widgets/message_bubble.dart';

class OverlayApp extends StatefulWidget {
  const OverlayApp({super.key});

  @override
  State<OverlayApp> createState() => _OverlayAppState();
}

class _OverlayAppState extends State<OverlayApp>
    with TickerProviderStateMixin {
  bool _isExpanded = false;
  final TextEditingController _taskController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isSent = false;
  bool _isListening = false;
  final stt.SpeechToText _speech = stt.SpeechToText();
  final List<ChatMessage> _messages = [];

  late final AiService _aiService;
  late final ScreenAutomationService _screenService;
  late final AppLauncherService _appLauncher;
  late final ShizukuService _shizukuService;
  late final Future<void> _servicesReady;
  StreamSubscription<dynamic>? _overlaySubscription;
  TaskExecutor? _executor;
  Future<void> _overlayHistoryWrite = Future<void>.value();

  // Gemini key for voice chat
  String _geminiVoiceKey = '';
  String _voiceGender = 'female';

  // AI Partner state - reactions & animation
  String _partnerMood = 'neutral'; // neutral, happy, listening, thinking, error
  late AnimationController _pulseController;
  late AnimationController _thinkingController;
  late Animation<double> _pulseAnimation;
  late Animation<double> _thinkingAnimation;

  // Voice conversation state
  bool _isVoiceConversationMode = false;

  @override
  void initState() {
    super.initState();
    _speech.initialize();

    _aiService = AiService();
    _screenService = ScreenAutomationService();
    _appLauncher = AppLauncherService();
    _shizukuService = ShizukuService();
    _servicesReady = _initializeServices();
    _overlaySubscription = FlutterOverlayWindow.overlayListener.listen(
      _handleMainAppEvent,
    );

    // Load Gemini voice key
    _loadVoiceSettings();

    // Animations for partner circle
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _thinkingController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);
    _thinkingAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _thinkingController, curve: Curves.easeInOut),
    );

    // Welcome message
    _messages.add(
      ChatMessage(
        role: 'assistant',
        content: 'Hi! I am your AI partner. Talk to me or ask me to do tasks on your phone.',
      ),
    );
  }

  Future<void> _loadVoiceSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _geminiVoiceKey = prefs.getString('gemini_voice_api_key') ?? '';
    _voiceGender = prefs.getString('voice_gender') ?? 'female';
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _thinkingController.dispose();
    _overlaySubscription?.cancel();
    _taskController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleMainAppEvent(dynamic event) {
    if (event is! String || !event.startsWith('OVERLAY_')) return;

    final separator = event.indexOf('|');
    final type = separator == -1 ? event : event.substring(0, separator);
    final message = separator == -1 ? '' : event.substring(separator + 1);

    if (type == 'OVERLAY_HISTORY') {
      try {
        final decoded = jsonDecode(utf8.decode(base64Decode(message))) as List;
        final history = decoded
            .map(
              (item) =>
                  ChatMessage.fromJson(Map<String, dynamic>.from(item as Map)),
            )
            .toList();
        if (!mounted) return;
        setState(() {
          _messages
            ..clear()
            ..addAll(history);
          _isSent = true;
          _scrollToBottom();
        });
      } catch (error) {
        log('Overlay history sync failed: $error');
      }
      return;
    }

    if (type == 'OVERLAY_RESET') {
      if (!mounted) return;
      setState(() {
        _isExpanded = false;
        _isSent = false;
      });
      return;
    }

    if (message.isEmpty || !mounted) return;
    setState(() {
      _isSent = type != 'OVERLAY_TASK_FINISHED';
      _messages.add(ChatMessage(role: 'assistant', content: message));
      _scrollToBottom();
    });
  }

  Future<void> _initializeServices() async {
    final intent = const AndroidIntent(
      action: 'com.orailnoor.strangeragent.REGISTER_BACKGROUND_CHANNELS',
      package: 'com.orailnoor.strangeragent',
    );
    try {
      await intent.sendBroadcast();
    } catch (e) {
      log("Broadcast error: $e");
    }
    await Future.delayed(const Duration(milliseconds: 150));
    await _aiService.init();
    try {
      await _shizukuService.checkAvailability();
    } catch (e) {
      log("Shizuku check error: $e");
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _persistOverlayMessage(ChatMessage message) {
    _overlayHistoryWrite = _overlayHistoryWrite
        .then((_) => ChatHistoryService.appendOverlayMessage(message.toJson()))
        .catchError((Object error) {
          log('Overlay history handoff failed: $error');
        });
  }

  void _setPartnerMood(String mood) {
    if (mounted) {
      setState(() => _partnerMood = mood);
    }
  }

  // Continuous voice conversation with Gemini
  Future<void> _startVoiceConversation() async {
    if (_isVoiceConversationMode) return;

    setState(() => _isVoiceConversationMode = true);
    _setPartnerMood('listening');

    // First message prompt
    final greetingMessage = ChatMessage(
      role: 'assistant',
      content: 'I am listening! What would you like to talk about?',
    );
    setState(() {
      _messages.add(greetingMessage);
    });
    _persistOverlayMessage(greetingMessage);

    // Start continuous listening loop
    await _voiceConversationLoop();
  }

  Future<void> _voiceConversationLoop() async {
    while (_isVoiceConversationMode && mounted) {
      _setPartnerMood('listening');
      
      final completer = Completer<String>();

      await _speech.listen(
        onResult: (SpeechRecognitionResult result) {
          if (result.finalResult && !completer.isCompleted) {
            completer.complete(result.recognizedWords);
          }
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.confirmation,
          partialResults: false,
        ),
      );

      // Wait for speech input with timeout
      final userText = await completer.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => '',
      ).catchError((_) => '');

      if (userText.isEmpty) {
        // No speech detected - ask if they're still there
        if (mounted) {
          final timeoutMsg = ChatMessage(
            role: 'assistant',
            content: 'Are you still there? Tap the mic or type to continue.',
          );
          setState(() {
            _messages.add(timeoutMsg);
          });
          _persistOverlayMessage(timeoutMsg);
        }
        await Future.delayed(const Duration(seconds: 5));
        continue;
      }

      // Add user message
      final userMessage = ChatMessage(role: 'user', content: userText);
      setState(() {
        _messages.add(userMessage);
        _scrollToBottom();
      });
      _persistOverlayMessage(userMessage);

      // Check if user wants to see screen
      if (_wantsScreenView(userText)) {
        _setPartnerMood('thinking');
        final screenResult = await _readAndAnswerScreenQuestion(userText);
        final response = ChatMessage(role: 'assistant', content: screenResult);
        setState(() {
          _messages.add(response);
          _scrollToBottom();
        });
        _persistOverlayMessage(response);
        continue;
      }

      // Check if user wants an action
      if (_wantsAction(userText) && _geminiVoiceKey.isEmpty) {
        _setPartnerMood('thinking');
        // Use main AI for task execution
        final actionMsg = ChatMessage(
          role: 'assistant',
          content: "Let me do that for you! Please type it in the chat box below so I can process it properly.",
        );
        setState(() {
          _messages.add(actionMsg);
        });
        continue;
      }

      // Use Gemini for conversation (or task routing)
      _setPartnerMood('thinking');
      try {
        String responseText = '';
        if (_geminiVoiceKey.isNotEmpty) {
          await for (final chunk in _aiService.sendVoiceMessage(
            userText,
            geminiKey: _geminiVoiceKey,
          )) {
            responseText = chunk;
          }
        } else {
          responseText = await _aiService.sendMessage(
            userText,
            isAgentMode: false,
          );
        }

        if (responseText.isEmpty) {
          responseText = 'I heard you. How can I help?';
        }

        _setPartnerMood('happy');
        final response = ChatMessage(role: 'assistant', content: responseText);
        setState(() {
          _messages.add(response);
          _scrollToBottom();
        });
        _persistOverlayMessage(response);

        // Speak the response via TTS if we have Gemini key
        if (_geminiVoiceKey.isNotEmpty) {
          // System TTS will speak the response
          await _speakResponse(responseText);
        }
      } catch (e) {
        _setPartnerMood('error');
        final errorMsg = ChatMessage(
          role: 'assistant',
          content: 'Sorry, I had trouble responding. Could you repeat that?',
        );
        setState(() {
          _messages.add(errorMsg);
        });
      }

      // Brief pause before listening again
      await Future.delayed(const Duration(milliseconds: 500));
    }
  }

  bool _wantsScreenView(String text) {
    final keywords = [
      "what's on my screen", "what is on my screen", "read screen",
      "look at screen", "what do you see", "what is on the screen",
      "tell me what you see", "screen",
    ];
    return keywords.any((kw) => text.toLowerCase().contains(kw));
  }

  bool _wantsAction(String text) {
    final keywords = [
      'open ', 'send ', 'call ', 'set alarm', 'set volume',
      'search for', 'find ',
    ];
    return keywords.any((kw) => text.toLowerCase().startsWith(kw));
  }

  Future<String> _readAndAnswerScreenQuestion(String question) async {
    try {
      await _servicesReady;
      if (await _screenService.waitUntilReady()) {
        final screenDump = await _screenService.dumpScreen();
        if (screenDump.isNotEmpty && _geminiVoiceKey.isNotEmpty) {
          // Use Gemini to understand the screen
          final response = await http.post(
            Uri.parse(
              'https://generativelanguage.googleapis.com/v1beta/models/'
              'gemini-2.0-flash-001:generateContent?key=$_geminiVoiceKey',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': 'Here is the screen content:\n\n$screenDump\n\nUser asks: $question\n\nAnswer briefly and naturally.'},
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.3,
                'maxOutputTokens': 512,
              },
            }),
          );

          if (response.statusCode == 200) {
            final data = jsonDecode(response.body);
            return data['candidates'][0]['content']['parts'][0]['text'] ?? 
                'I can see the screen but could not read it properly.';
          }
        }
        return 'I can see your screen. What would you like me to do?';
      }
      return 'I need accessibility permission to see your screen. Please enable it in Settings.';
    } catch (e) {
      return 'I had trouble reading the screen. Please try again.';
    }
  }

  Future<void> _speakResponse(String text) async {
    // Use system TTS to speak the response
    // The voice_service handles this
    try {
      final intent = AndroidIntent(
        action: 'com.orailnoor.strangeragent.SPEAK',
        arguments: {'text': text, 'gender': _voiceGender},
      );
      await intent.sendBroadcast();
    } catch (_) {}
  }

  Future<void> _stopVoiceConversation() async {
    _isVoiceConversationMode = false;
    await _speech.stop();
    _setPartnerMood('neutral');
    if (mounted) {
      setState(() {});
    }
  }

  // Single voice input (tap mic, speak once)
  Future<void> _toggleListening() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }

    setState(() => _isListening = true);
    _setPartnerMood('listening');

    await _speech.listen(
      onResult: (SpeechRecognitionResult result) {
        if (result.finalResult) {
          setState(() {
            _isListening = false;
            _taskController.text = result.recognizedWords;
          });
          _sendTask(result.recognizedWords);
        }
      },
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.confirmation,
        partialResults: false,
      ),
    );
    _setPartnerMood('neutral');
  }

  Future<void> _sendTask(String task) async {
    if (task.trim().isEmpty || _isSent) return;

    final userTask = task.trim();
    final userMessage = ChatMessage(role: 'user', content: userTask);
    setState(() {
      _isSent = true;
      _messages.add(userMessage);
      _scrollToBottom();
    });
    _persistOverlayMessage(userMessage);

    _taskController.clear();

    await _servicesReady;
    if (!await _screenService.waitUntilReady()) {
      if (mounted) {
        final errorMessage = ChatMessage(
          role: 'assistant',
          content: 'The background accessibility bridge did not respond. Close and reopen the floating overlay, then try again.',
        );
        setState(() {
          _isSent = false;
          _messages.add(errorMessage);
          _scrollToBottom();
        });
        _persistOverlayMessage(errorMessage);
      }
      return;
    }

    _setPartnerMood('thinking');
    try {
      _executor = TaskExecutor(
        aiService: _aiService,
        screenService: _screenService,
        appLauncher: _appLauncher,
        shizukuService: _shizukuService,
        onProgress: (msg) {
          log("Overlay Task Progress: $msg");
          if (mounted) {
            final progressMessage = ChatMessage(role: 'assistant', content: msg);
            setState(() {
              _messages.add(progressMessage);
              _scrollToBottom();
            });
            _persistOverlayMessage(progressMessage);
          }
        },
      );

      _executor!.executeTask(userTask).then((res) {
        log("Overlay Task Finished");
        _setPartnerMood('happy');
        if (mounted) {
          final resultMessage = ChatMessage(role: 'assistant', content: res);
          setState(() {
            _isSent = false;
            _messages.add(resultMessage);
            _scrollToBottom();
          });
          _persistOverlayMessage(resultMessage);
        }
      }).catchError((e) {
        log("Overlay Task Error: $e");
        _setPartnerMood('error');
        if (mounted) {
          final errorMessage = ChatMessage(
            role: 'assistant',
            content: 'I could not complete that task. Please try again.',
          );
          setState(() {
            _isSent = false;
            _messages.add(errorMessage);
            _scrollToBottom();
          });
          _persistOverlayMessage(errorMessage);
        }
      });
    } catch (e) {
      log("Overlay Task Execution Exception: $e");
      _setPartnerMood('error');
      if (mounted) {
        final errorMessage = ChatMessage(
          role: 'assistant',
          content: 'I could not complete that task. Please try again.',
        );
        setState(() {
          _isSent = false;
          _messages.add(errorMessage);
          _scrollToBottom();
        });
        _persistOverlayMessage(errorMessage);
      }
    }
  }

  OverlayPosition? _savedBubblePosition;

  Future<void> _toggleExpanded() async {
    if (!_isExpanded) {
      _savedBubblePosition = await FlutterOverlayWindow.getOverlayPosition();
      final initialPosition = OverlayPosition(
        10,
        _savedBubblePosition?.y ?? 300,
      );
      await FlutterOverlayWindow.moveOverlay(initialPosition);
      await FlutterOverlayWindow.resizeOverlay(300, 420, false);
      setState(() {
        _isExpanded = true;
        _scrollToBottom();
      });
    } else {
      await FlutterOverlayWindow.resizeOverlay(60, 60, true);
      if (_savedBubblePosition != null) {
        await FlutterOverlayWindow.moveOverlay(_savedBubblePosition!);
      }
      setState(() => _isExpanded = false);
      // Stop voice conversation when minimizing
      if (_isVoiceConversationMode) {
        await _stopVoiceConversation();
      }
    }
  }

  Future<void> _openMainApp() async {
    if (mounted) {
      setState(() {
        _isExpanded = false;
        _isSent = false;
      });
    }
    if (_isVoiceConversationMode) {
      await _stopVoiceConversation();
    }
    await _overlayHistoryWrite;
    const intent = AndroidIntent(
      action: 'android.intent.action.MAIN',
      category: 'android.intent.category.LAUNCHER',
      package: 'com.orailnoor.strangeragent',
      componentName: 'com.orailnoor.strangeragent.MainActivity',
      flags: <int>[
        Flag.FLAG_ACTIVITY_NEW_TASK,
        Flag.FLAG_ACTIVITY_REORDER_TO_FRONT,
      ],
    );
    await intent.launch();
    await FlutterOverlayWindow.closeOverlay();
  }

  // Get mood color for the partner circle
  Color _getMoodColor() {
    switch (_partnerMood) {
      case 'happy':
        return const Color(0xFF10B981); // Green
      case 'listening':
        return const Color(0xFF3B82F6); // Blue
      case 'thinking':
        return const Color(0xFFF59E0B); // Amber
      case 'error':
        return const Color(0xFFEF4444); // Red
      default:
        return const Color(0xFF7C3AED); // Purple (neutral)
    }
  }

  // Get mood icon/emoji
  String _getMoodIcon() {
    switch (_partnerMood) {
      case 'happy':
        return '😊';
      case 'listening':
        return '👂';
      case 'thinking':
        return '🤔';
      case 'error':
        return '😅';
      default:
        return '🤖';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Center(child: _buildContent()),
    );
  }

  Widget _buildContent() {
    if (!_isExpanded) {
      return _buildPartnerBubble();
    }
    return _buildExpandedPanel();
  }

  /// Floating partner bubble with reactions
  Widget _buildPartnerBubble() {
    return GestureDetector(
      onTap: _toggleExpanded,
      onLongPress: () => _startVoiceConversation(),
      child: SizedBox.expand(
        child: AnimatedBuilder(
          animation: _pulseAnimation,
          builder: (context, child) {
            return Transform.scale(
              scale: _partnerMood == 'thinking' 
                  ? 1.0 + (_thinkingAnimation.value * 0.05)
                  : _pulseAnimation.value,
              child: Container(
                decoration: BoxDecoration(
                  color: _getMoodColor().withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _getMoodColor().withValues(alpha: 0.6),
                    width: 2.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: _getMoodColor().withValues(alpha: 0.3),
                      blurRadius: _partnerMood == 'thinking' ? 15 : 8,
                      spreadRadius: _partnerMood == 'listening' ? 2 : 1,
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(4),
                child: Container(
                  decoration: const BoxDecoration(
                    color: Color(0xFF1C1135),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(
                      _getMoodIcon(),
                      style: TextStyle(
                        fontSize: _partnerMood == 'thinking' ? 22 : 26,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // Expanded chat panel - similar to original but with voice conversation button
  Widget _buildExpandedPanel() {
    return OverflowBox(
      minWidth: 300,
      maxWidth: 300,
      minHeight: 420,
      maxHeight: 420,
      alignment: Alignment.center,
      child: Container(
        width: 300,
        height: 420,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 12,
              spreadRadius: 2,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          children: [
            // Header with partner mood
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: _getMoodColor().withValues(alpha: 0.08),
                border: const Border(
                  bottom: BorderSide(color: Color(0xFFF2F2F2), width: 1),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Text(_getMoodIcon(), style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 8),
                      const Text(
                        'Your Partner',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                      ),
                      if (_isVoiceConversationMode)
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.mic, size: 10, color: Colors.green),
                              SizedBox(width: 3),
                              Text(
                                'Voice',
                                style: TextStyle(fontSize: 9, color: Colors.green, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      // Voice conversation toggle
                      GestureDetector(
                        onTap: () {
                          if (_isVoiceConversationMode) {
                            _stopVoiceConversation();
                          } else {
                            _startVoiceConversation();
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: _isVoiceConversationMode
                                ? Colors.green.withValues(alpha: 0.15)
                                : const Color(0xFFF2F2F5),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _isVoiceConversationMode
                                ? Icons.headset_mic
                                : Icons.headset_outlined,
                            color: _isVoiceConversationMode
                                ? Colors.green
                                : Colors.black54,
                            size: 16,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => unawaited(_openMainApp()),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(
                            Icons.open_in_new_rounded,
                            color: Colors.black45,
                            size: 16,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: _toggleExpanded,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: const BoxDecoration(
                            color: Color(0xFFF2F2F5),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.remove,
                            color: Colors.black54,
                            size: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Messages
            Expanded(
              child: Container(
                color: const Color(0xFFF8FAFC),
                child: ListView.builder(
                  controller: _scrollController,
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _messages.length,
                  itemBuilder: (context, index) =>
                      MessageBubble(message: _messages[index]),
                ),
              ),
            ),

            // Input area
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: Color(0xFFF2F2F2), width: 1),
                ),
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(24),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Colors.grey.shade200,
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _taskController,
                              style: const TextStyle(
                                fontSize: 12, color: Colors.black87,
                              ),
                              decoration: const InputDecoration(
                                hintText: 'Type or hold mic to talk...',
                                hintStyle: TextStyle(
                                  fontSize: 11, color: Colors.grey,
                                ),
                                border: InputBorder.none,
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(vertical: 6),
                              ),
                              onSubmitted: (val) => _sendTask(val),
                            ),
                          ),
                          if (!_isSent)
                            GestureDetector(
                              onTap: _toggleListening,
                              child: Icon(
                                _isListening ? Icons.mic : Icons.mic_none,
                                color: _isListening
                                    ? Colors.red
                                    : const Color(0xFF7C3AED),
                                size: 16,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _isSent
                      ? const SizedBox(
                          width: 28,
                          height: 28,
                          child: Padding(
                            padding: EdgeInsets.all(6),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.black,
                            ),
                          ),
                        )
                      : GestureDetector(
                          onTap: () => _sendTask(_taskController.text),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: _getMoodColor(),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.send_rounded,
                              color: Colors.white,
                              size: 14,
                            ),
                          ),
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
