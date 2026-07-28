import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppLockScreen extends StatefulWidget {
  final Widget child;
  const AppLockScreen({super.key, required this.child});

  static Future<bool> isLockEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('app_lock_enabled') ?? false;
  }

  static Future<void> setLockEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('app_lock_enabled', enabled);
  }

  static Future<bool> verifyPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString('app_lock_pin') ?? '0000';
    return pin == stored;
  }

  static Future<void> setPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_lock_pin', pin);
  }

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen>
    with WidgetsBindingObserver {
  bool _isLocked = true;
  bool _isAuthenticated = false;
  String _enteredPin = '';
  String? _errorText;
  bool _isSettingUp = false;
  String _newPin = '';
  String _confirmPin = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkLockStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _isAuthenticated) {
      setState(() => _isLocked = true);
    }
  }

  Future<void> _checkLockStatus() async {
    final enabled = await AppLockScreen.isLockEnabled();
    if (!enabled) {
      setState(() {
        _isLocked = false;
        _isAuthenticated = true;
      });
    }
  }

  Future<void> _handleSetPinButton() async {
    final enabled = await AppLockScreen.isLockEnabled();
    if (enabled) {
      final shouldDisable = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Disable App Lock'),
          content: const Text(
            'Enter your current PIN to disable app lock.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              child: const Text('Disable'),
            ),
          ],
        ),
      );
      if (shouldDisable == true) {
        setState(() {
          _enteredPin = '';
          _errorText = null;
          _isLocked = true;
          _isAuthenticated = false;
        });
      }
      return;
    }

    setState(() {
      _isSettingUp = true;
      _newPin = '';
      _confirmPin = '';
      _enteredPin = '';
      _errorText = null;
    });
  }

  void _onKeyPressed(String value) {
    setState(() {
      _errorText = null;
      if (_isSettingUp) {
        if (_newPin.isEmpty) {
          _newPin += value;
          if (_newPin.length == 4) {
            _enteredPin = _newPin;
          }
        } else if (_newPin.length == 4 && _confirmPin.length < 4) {
          _confirmPin += value;
          if (_confirmPin.length == 4) {
            if (_newPin == _confirmPin) {
              AppLockScreen.setPin(_newPin);
              AppLockScreen.setLockEnabled(true);
              _isSettingUp = false;
              _isLocked = false;
              _isAuthenticated = true;
              _newPin = '';
              _confirmPin = '';
              _enteredPin = '';
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text('App Lock enabled'),
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  behavior: SnackBarBehavior.floating,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              );
            } else {
              _errorText = 'PINs do not match. Try again.';
              _newPin = '';
              _confirmPin = '';
              _enteredPin = '';
            }
          }
        }
      } else if (_isLocked) {
        _enteredPin += value;
        if (_enteredPin.length == 4) {
          _verifyPin();
        }
      }
    });
  }

  void _onBackspace() {
    setState(() {
      if (_isSettingUp) {
        if (_confirmPin.isNotEmpty) {
          _confirmPin = _confirmPin.substring(0, _confirmPin.length - 1);
        } else if (_newPin.isNotEmpty) {
          _newPin = _newPin.substring(0, _newPin.length - 1);
        }
      } else if (_isLocked) {
        if (_enteredPin.isNotEmpty) {
          _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
        }
      }
    });
  }

  Future<void> _verifyPin() async {
    final valid = await AppLockScreen.verifyPin(_enteredPin);
    if (valid) {
      setState(() {
        _isLocked = false;
        _isAuthenticated = true;
        _errorText = null;
      });
    } else {
      setState(() {
        _enteredPin = '';
        _errorText = 'Incorrect PIN';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isLocked) return widget.child;

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0C0A15) : const Color(0xFFF8FAFC),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 60),
                Icon(
                  _isSettingUp ? Icons.lock_outline_rounded : Icons.lock_rounded,
                  size: 64,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 24),
                Text(
                  _isSettingUp
                      ? (_newPin.isEmpty ? 'Set New PIN' : 'Confirm PIN')
                      : (_isLocked ? 'Enter PIN' : 'Stranger Agent'),
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    color: isDark ? Colors.white : const Color(0xFF1E293B),
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _isSettingUp
                      ? (_newPin.isEmpty
                          ? 'Choose a 4-digit PIN to protect the app'
                          : 'Re-enter your PIN')
                      : 'Enter your 4-digit PIN to continue',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                  ),
                ),
                const SizedBox(height: 40),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(4, (i) {
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _getDotColor(i),
                        border: Border.all(
                          color: _getDotBorderColor(isDark),
                          width: 2,
                        ),
                      ),
                    );
                  }),
                ),
                if (_errorText != null) ...[
                  const SizedBox(height: 20),
                  Text(
                    _errorText!,
                    style: TextStyle(
                      color: Colors.redAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 40),
                _buildNumpad(isDark),
                const SizedBox(height: 32),
                if (!_isSettingUp)
                  TextButton(
                    onPressed: () => _handleSetPinButton(),
                    child: Text(
                      _isLocked ? 'Forgot PIN?' : 'Set App Lock',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _getDotColor(int index) {
    final count = _isSettingUp
        ? (_newPin.isEmpty ? _enteredPin.length : _confirmPin.length)
        : _enteredPin.length;
    return index < count
        ? Theme.of(context).colorScheme.primary
        : Colors.transparent;
  }

  Color _getDotBorderColor(bool isDark) {
    return isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1);
  }

  Widget _buildNumpad(bool isDark) {
    return Column(
      children: List.generate(4, (row) {
        if (row == 3) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildNumpadButton('', isDark),
              _buildNumpadButton('0', isDark),
              _buildNumpadButton('backspace', isDark),
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(3, (col) {
            final num = (row * 3 + col + 1).toString();
            return _buildNumpadButton(num, isDark);
          }),
        );
      }),
    );
  }

  Widget _buildNumpadButton(String value, bool isDark) {
    if (value.isEmpty) return const SizedBox(width: 80, height: 70);

    final isBackspace = value == 'backspace';
    return Container(
      margin: const EdgeInsets.all(4),
      width: 76,
      height: 66,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => isBackspace ? _onBackspace() : _onKeyPressed(value),
          child: Center(
            child: isBackspace
                ? Icon(
                    Icons.backspace_outlined,
                    color: isDark ? Colors.white70 : Colors.black54,
                    size: 26,
                  )
                : Text(
                    value,
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
