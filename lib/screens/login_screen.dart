import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../constants/auth_storage.dart';
import '../errors/app_error_ui.dart';
import '../services/app_state.dart';
import '../widgets/loading_indicator.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  static const _demoUsername = 'demo';
  static const _demoPassword = 'password';
  static const _demoMasterServer = 'razglyadi.polyakov38.ru';

  final _formKey = GlobalKey<FormState>();
  // В режиме отладки автоматически заполняем поля для удобства разработки
  final _usernameController = TextEditingController(
    text: kDebugMode ? 'zolin' : '',
  );
  final _passwordController = TextEditingController(
    text: kDebugMode ? 'qweasdzxc' : '',
  );
  final _masterServerController = TextEditingController(
    text: kDebugMode ? 'razglyadi.polyakov38.ru' : '',
  );
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _rememberMe = true; // По умолчанию включено

  static const _secureStorage = FlutterSecureStorage();

  @override
  void initState() {
    super.initState();
    _loadSavedCredentials();
  }

  Future<void> _loadSavedCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final rememberMe = prefs.getBool(AuthStorageKeys.rememberMeKey) ?? true;
    final savedMasterServer = prefs.getString(AuthStorageKeys.masterServerKey);

    setState(() {
      _rememberMe = rememberMe;
      if (!kIsWeb &&
          savedMasterServer != null &&
          savedMasterServer.isNotEmpty) {
        _masterServerController.text = savedMasterServer;
      }
    });

    if (rememberMe) {
      final savedUsername = await _secureStorage.read(
        key: AuthStorageKeys.usernameKey,
      );
      final savedPassword = await _secureStorage.read(
        key: AuthStorageKeys.passwordKey,
      );

      if (savedUsername != null && savedUsername.isNotEmpty) {
        _usernameController.text = savedUsername;
      }
      if (savedPassword != null && savedPassword.isNotEmpty) {
        _passwordController.text = savedPassword;
      }
    }
  }

  Future<void> _saveCredentials() async {
    if (_rememberMe) {
      await _secureStorage.write(
        key: AuthStorageKeys.usernameKey,
        value: _usernameController.text,
      );
      await _secureStorage.write(
        key: AuthStorageKeys.passwordKey,
        value: _passwordController.text,
      );
    } else {
      await _secureStorage.delete(key: AuthStorageKeys.usernameKey);
      await _secureStorage.delete(key: AuthStorageKeys.passwordKey);
    }
  }

  Future<void> _saveRememberMe(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AuthStorageKeys.rememberMeKey, value);

    if (!value) {
      await _secureStorage.delete(key: AuthStorageKeys.usernameKey);
      await _secureStorage.delete(key: AuthStorageKeys.passwordKey);
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _masterServerController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final appState = context.read<AppState>();
    if (!kIsWeb) {
      final masterServer = _masterServerController.text.trim();
      if (masterServer.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Введите адрес master сервера'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
      await appState.setMasterServer(masterServer);
      if (!mounted) return;
    }

    if (appState.apiService == null) {
      await handleAppError(
        context,
        UnsupportedError('ApiService is not initialized'),
        fallbackMessage: 'Сервис ещё не готов. Попробуйте снова.',
        logMessage: 'Login attempted before ApiService initialization',
        redirectToLogin: false,
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      final success = await appState.login(
        _usernameController.text,
        _passwordController.text,
      );

      if (!mounted) return;

      if (success) {
        await _saveCredentials();
        // Навигация происходит автоматически через refreshListenable роутера
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Неверные учётные данные'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      await handleAppError(
        context,
        e,
        fallbackMessage: 'Не удалось выполнить вход. Попробуйте ещё раз.',
        logMessage: 'Login screen error',
        redirectToLogin: false,
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loginWithDemoAccount() async {
    setState(() {
      _usernameController.text = _demoUsername;
      _passwordController.text = _demoPassword;
      if (!kIsWeb && _masterServerController.text.trim().isEmpty) {
        _masterServerController.text = _demoMasterServer;
      }
    });

    await _login();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    if (appState.isInitializing) {
      return const Scaffold(
        backgroundColor: Color(0xFF1a1a1a),
        body: LoadingIndicator.splash(),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF1a1a1a),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.videocam, size: 80, color: Colors.white),
                const SizedBox(height: 24),
                const Text(
                  'Видеонаблюдение',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 48),
                if (!kIsWeb) ...[
                  TextFormField(
                    controller: _masterServerController,
                    style: const TextStyle(color: Colors.white),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: 'Master сервер',
                      hintText: 'razglyadi.polyakov38.ru',
                      labelStyle: const TextStyle(color: Colors.white70),
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF222222),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      prefixIcon: const Icon(
                        Icons.dns_outlined,
                        color: Colors.white70,
                      ),
                    ),
                    validator: (value) {
                      if (!kIsWeb && (value == null || value.trim().isEmpty)) {
                        return 'Введите адрес master сервера';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                TextFormField(
                  controller: _usernameController,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Имя пользователя',
                    labelStyle: const TextStyle(color: Colors.white70),
                    filled: true,
                    fillColor: const Color(0xFF222222),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                    prefixIcon: const Icon(Icons.person, color: Colors.white70),
                  ),
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Введите имя пользователя';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _passwordController,
                  style: const TextStyle(color: Colors.white),
                  obscureText: _obscurePassword,
                  decoration: InputDecoration(
                    labelText: 'Пароль',
                    labelStyle: const TextStyle(color: Colors.white70),
                    filled: true,
                    fillColor: const Color(0xFF222222),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                    prefixIcon: const Icon(Icons.lock, color: Colors.white70),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility
                            : Icons.visibility_off,
                        color: Colors.white70,
                      ),
                      onPressed: () {
                        setState(() {
                          _obscurePassword = !_obscurePassword;
                        });
                      },
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Введите пароль';
                    }
                    return null;
                  },
                  onFieldSubmitted: (_) => _login(),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Checkbox(
                      value: _rememberMe,
                      onChanged: (value) {
                        final newValue = value ?? true;
                        setState(() {
                          _rememberMe = newValue;
                        });
                        _saveRememberMe(newValue);
                      },
                      activeColor: const Color(0xFF1976d2),
                      checkColor: Colors.white,
                    ),
                    GestureDetector(
                      onTap: () {
                        final newValue = !_rememberMe;
                        setState(() {
                          _rememberMe = newValue;
                        });
                        _saveRememberMe(newValue);
                      },
                      child: const Text(
                        'Запомнить меня',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _isLoading ? null : _login,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1976d2),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: _isLoading
                      ? const LoadingIndicator.small()
                      : const Text(
                          'Войти',
                          style: TextStyle(fontSize: 16, color: Colors.white),
                        ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isLoading ? null : _loginWithDemoAccount,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white24),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.play_circle_outline),
                  label: const Text(
                    'Войти в демо',
                    style: TextStyle(fontSize: 15),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
