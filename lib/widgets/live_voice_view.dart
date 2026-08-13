import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/persona.dart';
import '../services/action_handler.dart';
import '../services/ai_service.dart';
import '../services/gemini_live_service.dart';

/// One slide shown on the live board while the persona teaches.
class LiveBoardSlide {
  final String contentType; // 'text' | 'image'
  final String content;
  final String? imageKeywords;
  const LiveBoardSlide({
    required this.contentType,
    required this.content,
    this.imageKeywords,
  });
}

/// Full-screen live voice panel for the "Live" mode.
///
/// Talks with the user in realtime through Gemini Live (STT + persona LLM +
/// speech in one stream) while every device task is routed to the existing
/// agent pipeline ([AiService] + [ActionHandler]) via the
/// `executeAgentTask` tool.
class LiveVoicePanel extends StatefulWidget {
  final AiService aiService;
  final ActionHandler actionHandler;
  final void Function(String role, String content)? onLog;

  const LiveVoicePanel({
    super.key,
    required this.aiService,
    required this.actionHandler,
    this.onLog,
  });

  @override
  State<LiveVoicePanel> createState() => _LiveVoicePanelState();
}

class _LiveVoicePanelState extends State<LiveVoicePanel>
    with SingleTickerProviderStateMixin {
  final GeminiLiveService _service = GeminiLiveService();

  Persona _persona = Persona.all.first;
  bool _active = false;
  bool _starting = false;
  bool _subtitlesEnabled = true;
  String _subtitleText = '';
  String _infoText = '';
  String _currentImageUrl = '';
  String _emotion = 'neutral';
  LiveVoiceStatus _status = LiveVoiceStatus.idle;
  final List<LiveBoardSlide> _boardSlides = [];

  String _apiKey = '';
  String _liveModel = GeminiLiveService.fallbackModels.first;
  double _temperature = 0.8;
  Timer? _statusDebounce;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    _apiKey = prefs.getString('gemini_voice_api_key') ?? '';
    _liveModel =
        prefs.getString('gemini_live_model') ?? GeminiLiveService.fallbackModels.first;
    _temperature = prefs.getDouble('gemini_live_temperature') ?? 0.8;
    _subtitlesEnabled = prefs.getBool('gemini_live_subtitles') ?? true;
    final personaId = prefs.getString('gemini_live_persona') ?? 'mahi';
    if (mounted) {
      setState(() {
        _persona = Persona.byId(personaId);
        _currentImageUrl = _persona.defaultImageUrl;
      });
    }
  }

  @override
  void dispose() {
    _statusDebounce?.cancel();
    unawaited(_service.stop());
    super.dispose();
  }

  void _log(String role, String content) {
    widget.onLog?.call(role, content);
  }

  // ─── Session control ───────────────────────────────────────────

  Future<void> _toggleSession() async {
    if (_active) {
      await _stopSession();
      return;
    }
    await _startSession();
  }

  Future<void> _startSession() async {
    if (_starting) return;
    if (_apiKey.isEmpty) {
      _showApiKeyRequired();
      return;
    }

    setState(() {
      _starting = true;
      _subtitleText = '';
      _infoText = 'Starting live session...';
    });
    _log('assistant', '🎙️ Live voice with ${_persona.name} (${_persona.voice}) starting...');

    try {
      _service
        ..onSubtitle = _onSubtitle
        ..onAnimationUpdate = _onAnimationUpdate
        ..onStatusChanged = _onStatusChanged
        ..onInfo = _onInfo
        ..onError = _onError
        ..onToolCall = _onToolCall;

      await _service.start(
        apiKey: _apiKey,
        persona: _persona,
        model: _liveModel,
        temperature: _temperature,
        subtitlesEnabled: _subtitlesEnabled,
      );

      if (mounted) {
        setState(() {
          _active = true;
          _starting = false;
        });
        _log('assistant',
            '✅ ${_persona.name} is live. Just talk - tasks will be handled by the agent automatically. Tap mic or say "bye" to end.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _starting = false;
          _active = false;
          _infoText = e.toString().replaceFirst('Exception: ', '');
        });
      }
      _log('assistant', '⚠️ Could not start live voice: $e');
    }
  }

  Future<void> _stopSession() async {
    await _service.stop();
    if (mounted) {
      setState(() {
        _active = false;
        _starting = false;
        _subtitleText = '';
        _infoText = 'Session ended. Tap the mic to talk again.';
      });
    }
    _log('assistant', 'Live voice session ended.');
  }

  void _showApiKeyRequired() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Gemini Live Key Required'),
        content: const Text(
          'Add your Gemini API key in Settings → Voice to enable live voice '
          'conversation with your persona.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // ─── Service callbacks ─────────────────────────────────────────

  void _onStatusChanged(LiveVoiceStatus status) {
    _statusDebounce?.cancel();
    _statusDebounce = Timer(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _status = status);
    });
  }

  void _onSubtitle(String text) {
    if (mounted) {
      setState(() => _subtitleText = text);
    }
    _log('assistant', text);
  }

  void _onInfo(String message) {
    if (mounted) setState(() => _infoText = message);
  }

  void _onError(String error) {
    if (mounted) {
      setState(() {
        _infoText = error;
        _active = false;
        _starting = false;
      });
    }
    _log('assistant', '⚠️ $error');
  }

  void _onAnimationUpdate(String emotion, String imageUrl) {
    if (mounted) {
      setState(() {
        _emotion = emotion;
        if (imageUrl.isNotEmpty) _currentImageUrl = imageUrl;
      });
    }
  }

  // ─── Tool bridge → existing agent pipeline ─────────────────────

  Future<ToolResult> _onToolCall(String name, Map<String, dynamic> args) async {
    developer.log('Live tool call: $name $args', name: 'LiveVoice');
    switch (name) {
      case 'executeAgentTask':
        return _executeAgentTask(args);
      case 'makePhoneCall':
        return _makePhoneCall(args);
      case 'executeBrowserAction':
        return _executeBrowserAction(args);
      case 'updateAnimationMetadata':
        return _updateAnimation(args);
      case 'updateLiveBoard':
        return _updateBoard(args);
      case 'startStudyTool':
        return _startStudyTool(args);
      case 'toggleSubtitles':
        return _toggleSubtitles(args);
      default:
        return {'result': 'Unknown tool: $name'};
    }
  }

  Future<ToolResult> _executeAgentTask(Map<String, dynamic> args) async {
    final goal = (args['goal'] as String?)?.trim() ?? '';
    if (goal.isEmpty) return {'result': 'No task goal provided.'};

    _log('assistant', '⚙️ Agent working on: $goal');
    if (mounted) setState(() => _infoText = 'Agent working on: $goal');

    try {
      // 1. Ask the user's configured model to plan the action.
      final response = await widget.aiService.sendMessage(goal, isAgentMode: true);
      // 2. Parse into an action and execute through the existing pipeline.
      final action = widget.aiService.parseAction(response);
      if (action != null) {
        final result = await widget.actionHandler.execute(
          action,
          aiService: widget.aiService,
          onProgress: (msg) => _log('assistant', '⚙️ $msg'),
        );
        final outcome = result.success
            ? (result.details ?? 'Task completed.')
            : 'Task failed: ${result.details ?? 'Unknown error'}';
        _log('assistant', '✅ $outcome');
        if (mounted) setState(() => _infoText = outcome);
        return {'result': outcome};
      }
      return {'result': response};
    } catch (e) {
      final err = 'Agent task error: ${e.toString()}';
      developer.log(err, name: 'LiveVoice');
      return {'result': err};
    }
  }

  Future<ToolResult> _makePhoneCall(Map<String, dynamic> args) async {
    final phoneNumber = (args['phoneNumber'] as String?)?.trim() ?? '';
    final contactName = (args['contactName'] as String?)?.trim() ?? '';
    if (phoneNumber.isEmpty && contactName.isEmpty) {
      return {'result': 'No phone number provided.'};
    }
    _log('assistant', '📞 Calling ${contactName.isNotEmpty ? contactName : phoneNumber}...');
    try {
      final result = await widget.actionHandler.makeOutboundCall(phoneNumber);
      return {'result': result};
    } catch (e) {
      return {'result': 'Call failed: ${e.toString()}'};
    }
  }

  Future<ToolResult> _executeBrowserAction(Map<String, dynamic> args) async {
    final action = (args['action'] as String?) ?? 'open_url';
    final query = (args['query'] as String?)?.trim() ?? '';
    final url = (args['url'] as String?)?.trim() ?? '';

    String target;
    switch (action) {
      case 'google_search':
        target = 'https://www.google.com/search?q=${Uri.encodeQueryComponent(query)}';
      case 'youtube_search':
        target = 'https://www.youtube.com/results?search_query=${Uri.encodeQueryComponent(query)}';
      case 'spotify_search':
        target = 'https://open.spotify.com/search/${Uri.encodeQueryComponent(query)}';
      case 'reels':
        target = 'https://www.instagram.com/reels/';
      case 'shorts':
        target = 'https://www.youtube.com/results?search_query=${Uri.encodeQueryComponent(query.isEmpty ? 'shorts' : query)}&sp=EgIYAQ%3D%3D';
      default:
        target = url.isNotEmpty ? url : 'https://www.google.com';
    }

    try {
      final ok = await launchUrl(Uri.parse(target), mode: LaunchMode.externalApplication);
      return {
        'result': ok ? 'Opened browser action $action.' : 'Could not open $action.',
      };
    } catch (e) {
      return {'result': 'Browser action failed: ${e.toString()}'};
    }
  }

  Future<ToolResult> _updateAnimation(Map<String, dynamic> args) async {
    final imageUrl = (args['imageUrl'] as String?)?.trim() ?? '';
    final emotion = (args['emotion'] as String?) ?? 'neutral';
    if (mounted) {
      setState(() {
        _emotion = emotion;
        if (imageUrl.isNotEmpty) _currentImageUrl = imageUrl;
      });
    }
    return {'result': 'Animation updated.'};
  }

  Future<ToolResult> _updateBoard(Map<String, dynamic> args) async {
    final action = (args['action'] as String?) ?? 'add';
    if (action == 'clear') {
      if (mounted) setState(() => _boardSlides.clear());
      return {'result': 'Board cleared.'};
    }
    final contentType = (args['contentType'] as String?) ?? 'text';
    final content = (args['content'] as String?) ?? '';
    final keywords = (args['imageKeywords'] as String?)?.trim();
    if (content.isEmpty) return {'result': 'No content for the slide.'};

    final slide = LiveBoardSlide(
      contentType: contentType,
      content: content,
      imageKeywords: keywords,
    );
    if (mounted) {
      setState(() {
        _boardSlides.add(slide);
        if (_boardSlides.length > 6) {
          _boardSlides.removeRange(0, _boardSlides.length - 6);
        }
      });
    }
    _log('assistant', '📋 Board: $content');
    return {'result': 'Slide added to the board.'};
  }

  Future<ToolResult> _startStudyTool(Map<String, dynamic> args) async {
    final tool = (args['tool'] as String?) ?? 'quiz';
    final topic = (args['topic'] as String?) ?? 'this topic';
    if (mounted) {
      _showStudyToolDialog(tool, topic);
    }
    return {'result': '$tool started on $topic.'};
  }

  Future<ToolResult> _toggleSubtitles(Map<String, dynamic> args) async {
    final enabled = (args['enabled'] as bool?) ?? true;
    if (mounted) {
      setState(() => _subtitlesEnabled = enabled);
    }
    return {'result': 'Subtitles ${enabled ? 'on' : 'off'}.'};
  }

  void _showStudyToolDialog(String tool, String topic) {
    final icon = switch (tool) {
      'flashcards' => Icons.style_rounded,
      'summary' => Icons.summarize_rounded,
      _ => Icons.quiz_rounded,
    };
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(icon, color: Theme.of(context).colorScheme.primary),
        title: Text('$tool started'),
        content: Text(
          'Focus on "$topic". I will guide you step by step with my voice - '
          'answer out loud and I will check your progress.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Let\'s go'),
          ),
        ],
      ),
    );
  }

  // ─── UI ────────────────────────────────────────────────────────

  Future<void> _selectPersona(Persona persona) async {
    if (_active) return; // cannot switch mid-session
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_live_persona', persona.id);
    if (mounted) {
      setState(() {
        _persona = persona;
        _currentImageUrl = persona.defaultImageUrl;
        _emotion = 'neutral';
        _subtitleText = '';
      });
    }
  }

  String _statusLabel() {
    switch (_status) {
      case LiveVoiceStatus.connecting:
        return 'Connecting...';
      case LiveVoiceStatus.connected:
        return 'Connected';
      case LiveVoiceStatus.listening:
        return 'Listening... speak freely';
      case LiveVoiceStatus.speaking:
        return '${_persona.name} is speaking...';
      case LiveVoiceStatus.error:
        return 'Connection error';
      case LiveVoiceStatus.idle:
        return _active ? 'Ready' : 'Tap to start';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      children: [
        _buildPersonaSelector(isDark),
        Expanded(
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(
              children: [
                _buildAvatar(isDark),
                const SizedBox(height: 12),
                Text(
                  _statusLabel(),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _active
                        ? (_status == LiveVoiceStatus.speaking
                              ? Theme.of(context).colorScheme.primary
                              : Colors.green)
                        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _persona.tagline,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 20),
                _buildMicButton(isDark),
                if (_active) _buildWaveform(isDark),
                const SizedBox(height: 16),
                if (_infoText.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      _infoText,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: isDark ? const Color(0xFF9E9BAC) : const Color(0xFF6C6A7C),
                      ),
                    ),
                  ),
                if (_subtitlesEnabled && _subtitleText.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _buildSubtitles(isDark),
                ],
                if (_boardSlides.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  _buildLiveBoard(isDark),
                ],
                const SizedBox(height: 10),
                _buildHintRow(isDark),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPersonaSelector(bool isDark) {
    return SizedBox(
      height: 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        itemCount: Persona.all.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final p = Persona.all[index];
          final selected = p.id == _persona.id;
          return GestureDetector(
            onTap: () => _selectPersona(p),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: selected
                    ? p.color.withValues(alpha: 0.18)
                    : (isDark ? const Color(0xFF1C1135) : const Color(0xFFF1F0FF)),
                border: Border.all(
                  color: selected ? p.color : Colors.transparent,
                  width: 1.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(p.emoji, style: const TextStyle(fontSize: 15)),
                  const SizedBox(width: 5),
                  Text(
                    p.name,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.bold : FontWeight.w500,
                      color: selected ? p.color : (isDark ? Colors.white : const Color(0xFF1E293B)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildAvatar(bool isDark) {
    final image = _currentImageUrl.isNotEmpty
        ? Image.network(
            _currentImageUrl,
            width: 130,
            height: 130,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              return _avatarFallback(isDark);
            },
            errorBuilder: (_, _, _) => _avatarFallback(isDark),
          )
        : null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      width: 150,
      height: 150,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _persona.color.withValues(alpha: 0.10),
        border: Border.all(
          color: _active ? _persona.color : _persona.color.withValues(alpha: 0.4),
          width: _active ? 3 : 2,
        ),
        boxShadow: [
          BoxShadow(
            color: _persona.color.withValues(alpha: _active ? 0.30 : 0.12),
            blurRadius: _active ? 28 : 12,
            spreadRadius: _active ? 6 : 2,
          ),
        ],
      ),
      child: Stack(
        children: [
          ClipOval(
            child: image ??
                Center(
                  child: Text(
                    _persona.emoji,
                    style: const TextStyle(fontSize: 52),
                  ),
                ),
          ),
          if (_emotion != 'neutral')
            Positioned(
              bottom: 6,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _emotion.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _avatarFallback(bool isDark) {
    return Container(
      color: isDark ? const Color(0xFF1C1135) : const Color(0xFFEDE9FE),
      child: Center(
        child: Text(_persona.emoji, style: const TextStyle(fontSize: 48)),
      ),
    );
  }

  Widget _buildMicButton(bool isDark) {
    final color = _active
        ? (_status == LiveVoiceStatus.speaking
              ? Theme.of(context).colorScheme.primary
              : Colors.green)
        : _persona.color;
    final size = _active ? 190.0 : 150.0;

    return GestureDetector(
      onTap: _toggleSession,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: 0.12),
          border: Border.all(color: color, width: _active ? 4 : 2.5),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: _active ? 0.30 : 0.15),
              blurRadius: _active ? 34 : 16,
              spreadRadius: _active ? 10 : 4,
            ),
          ],
        ),
        child: _starting
            ? const CircularProgressIndicator(strokeWidth: 3)
            : Icon(
                _active ? Icons.stop_rounded : Icons.mic_rounded,
                size: _active ? 64 : 72,
                color: color,
              ),
      ),
    );
  }

  Widget _buildWaveform(bool isDark) {
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(7, (i) {
          final active = _status == LiveVoiceStatus.speaking;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: AnimatedContainer(
              duration: Duration(milliseconds: 250 + (i * 90)),
              width: 6,
              height: active ? 20.0 + (i.isEven ? 10 : 0) : 8,
              decoration: BoxDecoration(
                color: (active ? _persona.color : Colors.green)
                    .withValues(alpha: 0.5 + (i * 0.07)),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildSubtitles(bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1C1135) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? const Color(0xFF3B2A6B) : const Color(0xFFE0E7FF),
        ),
      ),
      child: Text(
        _subtitleText,
        style: TextStyle(
          fontSize: 14,
          height: 1.4,
          color: isDark ? Colors.white : const Color(0xFF1E293B),
        ),
      ),
    );
  }

  Widget _buildLiveBoard(bool isDark) {
    final slide = _boardSlides.last;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF241A45), Color(0xFF1C1135)]
              : const [Color(0xFFEEF2FF), Color(0xFFFAF5FF)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? const Color(0xFF3B2A6B) : const Color(0xFFC7D2FE),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.school_rounded,
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                'LIVE BOARD · ${_boardSlides.length}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: () => setState(() => _boardSlides.clear()),
                child: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (slide.contentType == 'image' && slide.imageKeywords != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(
                'https://source.unsplash.com/480x300/?${Uri.encodeQueryComponent(slide.imageKeywords!)}',
                height: 140,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _boardText(slide.content, isDark),
              ),
            )
          else
            _boardText(slide.content, isDark),
        ],
      ),
    );
  }

  Widget _boardText(String content, bool isDark) {
    return Text(
      content,
      style: TextStyle(
        fontSize: 14.5,
        height: 1.45,
        fontWeight: FontWeight.w500,
        color: isDark ? Colors.white : const Color(0xFF1E1B4B),
      ),
    );
  }

  Widget _buildHintRow(bool isDark) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        _hintChip(Icons.mic_none_rounded, 'Talk naturally', isDark),
        _hintChip(Icons.smart_toy_outlined, 'Persona talks back', isDark),
        _hintChip(Icons.bolt_rounded, 'Tasks run via agent', isDark),
      ],
    );
  }

  Widget _hintChip(IconData icon, String label, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
            ),
          ),
        ],
      ),
    );
  }
}
