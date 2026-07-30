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

  // Gemini key + voice settings
  String _geminiVoiceKey = '';
  String _voiceGender = 'female';
  String _voiceLanguage = 'en-US';

  // AI Partner mood system
  String _partnerMood = 'neutral';
  late AnimationController _pulseController;
  late AnimationController _thinkingController;
  late Animation<double> _pulseAnimation;
  late Animation<double> _thinkingAnimation;

  // Voice conversation mode
  bool _isVoiceModeActive = false;

  // Whether user wants direct voice conversation (no text needed)
  bool _directVoiceMode = false;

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

    _loadVoiceSettings();

    // Animations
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

    // Welcome with both options
    _messages.add(
      ChatMessage(
        role: 'assistant',
        content: 'Hi! I am your AI partner.\n\n'
            '🎤 Tap mic to speak once\n'
            '💬 Hold mic icon for live chat\n'
            '📝 Type to send command',
      ),
    );
  }

  Future<void> _loadVoiceSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _geminiVoiceKey = prefs.getString('gemini_voice_api_key') ?? '';
    _voiceGender = prefs.getString('voice_gender') ?? 'female';
    _voiceLanguage = prefs.getString('voice_language') ?? 'en-US';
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
        final history = decoded.map((item) =>
            ChatMessage.fromJson(Map<String, dynamic>.from(item as Map))).toList();
        if (!mounted) return;
        setState(() {
          _messages..clear()..addAll(history);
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
      setState(() { _isExpanded = false; _isSent = false; });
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
    try { await intent.sendBroadcast(); } catch (e) { log("Broadcast error: $e"); }
    await Future.delayed(const Duration(milliseconds: 150));
    await _aiService.init();
    try { await _shizukuService.checkAvailability(); } catch (e) { log("Shizuku error: $e"); }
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
        .catchError((Object error) { log('Overlay history failed: $error'); });
  }

  void _setMood(String mood) {
    if (mounted) setState(() => _partnerMood = mood);
  }

  // ─── DIRECT VOICE MODE (LIVE CONVERSATION) ───────────────────
  Future<void> _startDirectVoiceMode() async {
    if (_directVoiceMode) return;

    _directVoiceMode = true;
    _isVoiceModeActive = true;
    _setMood('listening');
    
    final msg = ChatMessage(
      role: 'assistant',
      content: _geminiVoiceKey.isNotEmpty
          ? '🎤 Live voice mode ON! Just speak naturally. Say "stop" to end.'
          : '🎤 Voice mode ON! Speak your command. Say "stop" to end.',
    );
    setState(() { _messages.add(msg); _scrollToBottom(); });
    _persistOverlayMessage(msg);

    _startVoiceLoop();
  }

  Future<void> _startVoiceLoop() async {
    while (_directVoiceMode && mounted) {
      await _listenOnceAndRespond();
    }
  }

  Future<void> _listenOnceAndRespond() async {
    _setMood('listening');
    
    String? speechText;
    try {
      speechText = await _listenForSpeech(timeoutSeconds: 10);
    } catch (_) {}

    if (speechText == null || speechText.isEmpty || !mounted) {
      if (_directVoiceMode) {
        // Still listening - just continue
        return;
      }
      return;
    }

    final userText = speechText.trim();

    // Check for stop command
    if (userText.toLowerCase() == 'stop' || userText.toLowerCase() == 'exit' || 
        userText.toLowerCase() == 'band koro' || userText.toLowerCase() == 'theme jao') {
      _directVoiceMode = false;
      _isVoiceModeActive = false;
      _setMood('neutral');
      final msg = ChatMessage(role: 'assistant', content: 'Voice mode stopped. Tap mic to speak anytime.');
      setState(() { _messages.add(msg); _scrollToBottom(); });
      _persistOverlayMessage(msg);
      return;
    }

    // Show user message
    final userMsg = ChatMessage(role: 'user', content: userText);
    setState(() { _messages.add(userMsg); _scrollToBottom(); });
    _persistOverlayMessage(userMsg);

    _setMood('thinking');

    // Process: is it a screen question, action, or conversation?
    try {
      String response;
      if (_wantsScreenView(userText)) {
        response = await _readAndAnswer(userText);
      } else if (_wantsAction(userText)) {
        response = await _executeActionFromVoice(userText);
      } else if (_geminiVoiceKey.isNotEmpty) {
        // Gemini conversation
        response = await _askGemini(userText);
      } else {
        response = await _aiService.sendMessage(userText, isAgentMode: false);
      }

      _setMood('happy');
      final respMsg = ChatMessage(role: 'assistant', content: response);
      setState(() { _messages.add(respMsg); _scrollToBottom(); });
      _persistOverlayMessage(respMsg);

      // Speak response via broadcast (TTS handles it in main app)
      await _broadcastSpeak(response);

    } catch (e) {
      _setMood('error');
      final errMsg = ChatMessage(role: 'assistant', content: 'Sorry, I had trouble. Please try again.');
      setState(() { _messages.add(errMsg); });
    }

    // Wait for TTS to finish before listening again
    await Future.delayed(const Duration(seconds: 2));
    // Brief small delay to let mic settle
    await Future.delayed(const Duration(milliseconds: 500));
  }

  Future<String> _listenForSpeech({int timeoutSeconds = 10}) async {
    final completer = Completer<String>();
    bool completed = false;

    await _speech.listen(
      onResult: (SpeechRecognitionResult result) {
        if (result.finalResult && !completed) {
          completed = true;
          completer.complete(result.recognizedWords);
        }
      },
      listenOptions: stt.SpeechListenOptions(
        listenMode: stt.ListenMode.confirmation,
        partialResults: false,
        localeId: _voiceLanguage,
      ),
    );

    final result = await completer.future.timeout(
      Duration(seconds: timeoutSeconds),
      onTimeout: () => '',
    ).catchError((_) => '');

    await _speech.stop();
    return result;
  }

  Future<String> _askGemini(String text) async {
    String response = '';
    await for (final chunk in _aiService.sendVoiceMessage(text, geminiKey: _geminiVoiceKey)) {
      response = chunk;
    }
    return response.isNotEmpty ? response : 'I heard you. What would you like me to do?';
  }

  Future<String> _executeActionFromVoice(String text) async {
    await _servicesReady;
    if (await _screenService.waitUntilReady()) {
      _executor = TaskExecutor(
        aiService: _aiService,
        screenService: _screenService,
        appLauncher: _appLauncher,
        shizukuService: _shizukuService,
        onProgress: (msg) {
          log("Voice Task: $msg");
        },
      );
      return await _executor!.executeTask(text);
    }
    return 'I need accessibility permission to do that.';
  }

  Future<void> _broadcastSpeak(String text) async {
    try {
      final intent = AndroidIntent(
        action: 'com.orailnoor.strangeragent.SPEAK',
        arguments: {'text': text, 'gender': _voiceGender, 'lang': _voiceLanguage},
      );
      await intent.sendBroadcast();
    } catch (_) {}
  }

  bool _wantsScreenView(String text) {
    final keywords = [
      "what's on", "what is on", "read screen", "look at", "what do you see",
      "screen", "my screen", "show screen",
      "পর্দা", "স্ক্রিন", "পর্দায় কী", "স্ক্রিনে কী",
    ];
    return keywords.any((kw) => text.toLowerCase().contains(kw));
  }

  bool _wantsAction(String text) {
    final lower = text.toLowerCase();
    final keywords = [
      'open ', 'send ', 'call ', 'set ', 'search ', 'find ', 'click ',
      'type ', 'scroll ', 'go to ', 'play ', 'launch ',
      'ওপেন ', 'কল ', 'পাঠা', 'খুঁজ', 'সেট ',
    ];
    return keywords.any((kw) => lower.startsWith(kw) || lower.contains(kw));
  }

  Future<String> _readAndAnswer(String question) async {
    try {
      await _servicesReady;
      if (await _screenService.waitUntilReady()) {
        final screenDump = await _screenService.dumpScreen();
        if (screenDump.isNotEmpty && _geminiVoiceKey.isNotEmpty) {
          final response = await http.post(
            Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash-001:generateContent?key=$_geminiVoiceKey'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [{'role': 'user', 'parts': [{'text': 'Screen content:\n$screenDump\n\nQuestion: $question\n\nAnswer briefly.'}]}],
              'generationConfig': {'temperature': 0.3, 'maxOutputTokens': 512},
            }),
          );
          if (response.statusCode == 200) {
            final data = jsonDecode(response.body);
            return data['candidates'][0]['content']['parts'][0]['text'] ?? 'I can see your screen but could not read it properly.';
          }
        }
        return 'I can see your screen. What would you like me to do?';
      }
      return 'I need accessibility permission to see your screen.';
    } catch (e) {
      return 'I had trouble reading the screen. Please try again.';
    }
  }

  // ─── SINGLE VOICE INPUT ──────────────────────────────────────
  Future<void> _toggleListening() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }

    // If voice mode already active, stop it first
    if (_directVoiceMode) {
      _directVoiceMode = false;
      _isVoiceModeActive = false;
      _setMood('neutral');
      await _speech.stop();
      setState(() => {});
      return;
    }

    setState(() => _isListening = true);
    _setMood('listening');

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
        localeId: _voiceLanguage,
      ),
    );
    _setMood('neutral');
  }

  // ─── TEXT TASK EXECUTION ─────────────────────────────────────
  Future<void> _sendTask(String task) async {
    if (task.trim().isEmpty || _isSent) return;

    final userTask = task.trim();
    final userMessage = ChatMessage(role: 'user', content: userTask);
    setState(() { _isSent = true; _messages.add(userMessage); _scrollToBottom(); });
    _persistOverlayMessage(userMessage);
    _taskController.clear();

    await _servicesReady;
    if (!await _screenService.waitUntilReady()) {
      if (mounted) {
        final errorMessage = ChatMessage(role: 'assistant', content: 'Accessibility bridge not ready. Please reopen the overlay.');
        setState(() { _isSent = false; _messages.add(errorMessage); _scrollToBottom(); });
        _persistOverlayMessage(errorMessage);
      }
      return;
    }

    _setMood('thinking');
    try {
      _executor = TaskExecutor(
        aiService: _aiService,
        screenService: _screenService,
        appLauncher: _appLauncher,
        shizukuService: _shizukuService,
        onProgress: (msg) {
          if (mounted) {
            final pm = ChatMessage(role: 'assistant', content: msg);
            setState(() { _messages.add(pm); _scrollToBottom(); });
            _persistOverlayMessage(pm);
          }
        },
      );

      final res = await _executor!.executeTask(userTask);
      _setMood('happy');
      if (mounted) {
        final resultMessage = ChatMessage(role: 'assistant', content: res);
        setState(() { _isSent = false; _messages.add(resultMessage); _scrollToBottom(); });
        _persistOverlayMessage(resultMessage);
      }
    } catch (e) {
      _setMood('error');
      if (mounted) {
        final errorMessage = ChatMessage(role: 'assistant', content: 'Task failed. Please try again.');
        setState(() { _isSent = false; _messages.add(errorMessage); _scrollToBottom(); });
        _persistOverlayMessage(errorMessage);
      }
    }
  }

  OverlayPosition? _savedBubblePosition;

  // ─── EXPAND / COLLAPSE ────────────────────────────────────────
  Future<void> _toggleExpanded() async {
    if (!_isExpanded) {
      // Expand: save position, resize to panel size
      try {
        _savedBubblePosition = await FlutterOverlayWindow.getOverlayPosition();
        await FlutterOverlayWindow.moveOverlay(const OverlayPosition(10, 100));
        await FlutterOverlayWindow.resizeOverlay(310, 460, false);
      } catch (e) {
        // If resize fails, close and reopen
        log("Resize failed, reopening: $e");
        try { await FlutterOverlayWindow.closeOverlay(); } catch (_) {}
        await FlutterOverlayWindow.showOverlay(
          enableDrag: true,
          overlayTitle: "StrangerAgent",
          overlayContent: "",
          flag: OverlayFlag.focusPointer,
          alignment: OverlayAlignment.topLeft,
          visibility: NotificationVisibility.visibilitySecret,
          positionGravity: PositionGravity.auto,
          startPosition: const OverlayPosition(10, 100),
          width: 310,
          height: 460,
        );
      }
      if (mounted) setState(() { _isExpanded = true; _scrollToBottom(); });
    } else {
      // Collapse: resize back to bubble
      try {
        await FlutterOverlayWindow.resizeOverlay(60, 60, true);
        if (_savedBubblePosition != null) {
          await FlutterOverlayWindow.moveOverlay(_savedBubblePosition!);
        }
      } catch (e) {
        log("Resize failed, reopening bubble: $e");
        try { await FlutterOverlayWindow.closeOverlay(); } catch (_) {}
        await FlutterOverlayWindow.showOverlay(
          enableDrag: true,
          overlayTitle: "StrangerAgent",
          overlayContent: "Floating Assistant",
          flag: OverlayFlag.focusPointer,
          alignment: OverlayAlignment.centerRight,
          visibility: NotificationVisibility.visibilitySecret,
          positionGravity: PositionGravity.auto,
          startPosition: _savedBubblePosition ?? const OverlayPosition(0, 200),
          width: 60,
          height: 60,
        );
      }
      if (mounted) setState(() => _isExpanded = false);
    }
  }

  Future<void> _openMainApp() async {
    if (mounted) setState(() { _isExpanded = false; _isSent = false; });
    _directVoiceMode = false;
    _isVoiceModeActive = false;
    await _overlayHistoryWrite;
    const intent = AndroidIntent(
      action: 'android.intent.action.MAIN',
      category: 'android.intent.category.LAUNCHER',
      package: 'com.orailnoor.strangeragent',
      componentName: 'com.orailnoor.strangeragent.MainActivity',
      flags: <int>[Flag.FLAG_ACTIVITY_NEW_TASK, Flag.FLAG_ACTIVITY_REORDER_TO_FRONT],
    );
    await intent.launch();
    await FlutterOverlayWindow.closeOverlay();
  }

  // ─── MOOD SYSTEM ─────────────────────────────────────────────
  Color _getMoodColor() {
    switch (_partnerMood) {
      case 'happy': return const Color(0xFF10B981);
      case 'listening': return const Color(0xFF3B82F6);
      case 'thinking': return const Color(0xFFF59E0B);
      case 'error': return const Color(0xFFEF4444);
      default: return const Color(0xFF7C3AED);
    }
  }

  String _getMoodIcon() {
    switch (_partnerMood) {
      case 'happy': return '😊';
      case 'listening': return '🎤';
      case 'thinking': return '🤔';
      case 'error': return '😅';
      default: return '🤖';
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
    if (!_isExpanded) return _buildPartnerBubble();
    return _buildExpandedPanel();
  }

  // ─── PARTNER BUBBLE ──────────────────────────────────────────
  Widget _buildPartnerBubble() {
    return GestureDetector(
      onTap: () {
        // Haptic-like visual feedback - quick flash
        _toggleExpanded();
      },
      onLongPress: () {
        // Long press = start direct voice mode immediately (with feedback)
        // Show visual indication first by changing mood
        _setMood('listening');
        Future.delayed(const Duration(milliseconds: 400), () {
          if (!mounted) return;
          _toggleExpanded();
          Future.delayed(const Duration(milliseconds: 600), () {
            if (!mounted) return;
            _startDirectVoiceMode();
          });
        });
      },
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
                  border: Border.all(color: _getMoodColor().withValues(alpha: 0.6), width: 2.5),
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
                  decoration: const BoxDecoration(color: Color(0xFF1C1135), shape: BoxShape.circle),
                  child: Center(child: Text(_getMoodIcon(), style: TextStyle(fontSize: _partnerMood == 'thinking' ? 22 : 26))),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  // ─── EXPANDED PANEL ──────────────────────────────────────────
  Widget _buildExpandedPanel() {
    return OverflowBox(
      minWidth: 310, maxWidth: 310, minHeight: 460, maxHeight: 460,
      alignment: Alignment.center,
      child: Container(
        width: 310, height: 460,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFFEAEAEA), width: 1),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.15), blurRadius: 12, spreadRadius: 2, offset: const Offset(0, 4))],
        ),
        child: Column(children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: _getMoodColor().withValues(alpha: 0.08),
              border: const Border(bottom: BorderSide(color: Color(0xFFF2F2F2), width: 1)),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Row(children: [
                Text(_getMoodIcon(), style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                const Text('Your Partner', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.black87)),
                if (_directVoiceMode)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: Colors.green.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.mic, size: 10, color: Colors.green),
                      SizedBox(width: 3),
                      Text('LIVE', style: TextStyle(fontSize: 9, color: Colors.green, fontWeight: FontWeight.bold)),
                    ]),
                  ),
              ]),
              Row(children: [
                // Direct Voice Chat Button (NEW - main feature)
                GestureDetector(
                  onTap: () {
                    if (_directVoiceMode) {
                      _directVoiceMode = false;
                      _isVoiceModeActive = false;
                      _setMood('neutral');
                      setState(() {});
                    } else {
                      _startDirectVoiceMode();
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: _directVoiceMode ? Colors.green : const Color(0xFF7C3AED).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(
                        _directVoiceMode ? Icons.headset_mic : Icons.wifi_tethering,
                        color: _directVoiceMode ? Colors.green : const Color(0xFF7C3AED),
                        size: 14,
                      ),
                      if (!_directVoiceMode) ...[
                        const SizedBox(width: 3),
                        const Text('Voice', style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Color(0xFF7C3AED))),
                      ],
                    ]),
                  ),
                ),
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: () => unawaited(_openMainApp()),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.open_in_new_rounded, color: Colors.black45, size: 16),
                  ),
                ),
                GestureDetector(
                  onTap: _toggleExpanded,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(color: Color(0xFFF2F2F5), shape: BoxShape.circle),
                    child: const Icon(Icons.remove, color: Colors.black54, size: 12),
                  ),
                ),
              ]),
            ]),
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
                itemBuilder: (context, index) => MessageBubble(message: _messages[index]),
              ),
            ),
          ),

          // Input
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFF2F2F2), width: 1)),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
            ),
            child: Row(children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.grey.shade200, width: 1.2),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _taskController,
                        style: const TextStyle(fontSize: 12, color: Colors.black87),
                        decoration: const InputDecoration(
                          hintText: 'Type or hold 🎤 for live voice...',
                          hintStyle: TextStyle(fontSize: 11, color: Colors.grey),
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
                          color: _isListening ? Colors.red : const Color(0xFF7C3AED),
                          size: 16,
                        ),
                      ),
                  ]),
                ),
              ),
              const SizedBox(width: 6),
              _isSent
                  ? const SizedBox(width: 28, height: 28, child: Padding(padding: EdgeInsets.all(6), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black)))
                  : GestureDetector(
                      onTap: () => _sendTask(_taskController.text),
                      child: Container(
                        width: 28, height: 28,
                        decoration: BoxDecoration(color: _getMoodColor(), shape: BoxShape.circle),
                        child: const Icon(Icons.send_rounded, color: Colors.white, size: 14),
                      ),
                    ),
            ]),
          ),
        ]),
      ),
    );
  }
}
