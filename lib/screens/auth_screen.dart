import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/generated/app_localizations.dart';
import '../services/api_config.dart';
import '../services/v2board_api.dart';
import '../theme/app_colors.dart';

import '../widgets/gradient_card.dart';
import '../widgets/animated_background.dart';
import '../widgets/flux_loader.dart';

enum AuthMode { login, register, reset }

class AuthScreen extends StatefulWidget {
  final VoidCallback onAuthed;
  const AuthScreen({super.key, required this.onAuthed});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _ButtonLoader extends StatefulWidget {
  const _ButtonLoader();

  @override
  State<_ButtonLoader> createState() => _ButtonLoaderState();
}

class _ButtonLoaderState extends State<_ButtonLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final shimmerX = (_controller.value * 2 - 1) * 1.2;
          return ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              children: [
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF2B2F36), Color(0xFF1C1F26)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                ),
                FractionalTranslation(
                  translation: Offset(shimmerX, 0),
                  child: Container(
                    width: 140,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0x22FFFFFF),
                          Color(0x88FFFFFF),
                          Color(0x22FFFFFF),
                        ],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AuthScreenState extends State<AuthScreen>
    with SingleTickerProviderStateMixin {
  final _api = V2BoardApi();
  final _config = ApiConfig();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _inviteController = TextEditingController();
  final _emailCodeController = TextEditingController();

  final _newPasswordController = TextEditingController();
  AuthMode _mode = AuthMode.login;
  bool _loading = false;
  String? _message;
  late final AnimationController _enterController;

  // 验证码倒计时相关
  int _countdown = 0;
  bool _isSendingVerify = false;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _enterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..forward();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _enterController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _inviteController.dispose();
    _emailCodeController.dispose();

    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      HapticFeedback.lightImpact();
      Map<String, dynamic> response;
      if (_mode == AuthMode.login) {
        response = await _api.login(
          _emailController.text,
          _passwordController.text,
        );
      } else if (_mode == AuthMode.register) {
        response = await _api.register(
          _emailController.text,
          _passwordController.text,
          inviteCode: _inviteController.text,
          emailCode: _emailCodeController.text,
        );
      } else {
        response = await _api.forgetPassword(
          _emailController.text,
          _emailCodeController.text,
          _newPasswordController.text,
        );
      }

      // 找回密码成功后返回登录页面，不执行登录成功回调
      if (_mode == AuthMode.reset) {
        if (mounted) {
          setState(() {
            _mode = AuthMode.login;
            _message = '密码重置成功，请使用新密码登录';
          });
          _emailCodeController.clear();
          _newPasswordController.clear();
        }
        return;
      }

      final token = (response['data'] ?? {})['token'];
      if (token is String && token.isNotEmpty) {
        await _config.setToken(token);
        // 确保 token 保存后立即刷新缓存
        await _config.refreshAuthCache();
      }
      final authData = (response['data'] ?? {})['auth_data'];
      if (authData is String && authData.isNotEmpty) {
        await _config.setAuthData(authData);
        // 确保 authData 保存后立即刷新缓存
        await _config.refreshAuthCache();
      }
      // 添加短暂延迟，确保数据已完全保存
      await Future.delayed(const Duration(milliseconds: 100));
      widget.onAuthed();
    } catch (e) {
      final msg = e is V2BoardApiException ? e.message : e.toString();
      setState(() {
        _message = msg;
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _sendVerify() async {
    if (_countdown > 0 || _isSendingVerify) return;

    // 点击时立即读取邮箱，去除首尾空格
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() {
        _message = '请先输入邮箱地址';
      });
      return;
    }

    if (kDebugMode) {
      debugPrint('[EmailVerify] mode=$_mode, empty=${email.isEmpty}, length=${email.length}');
    }

    // 1. 立即给反馈，消除延迟感
    setState(() {
      _isSendingVerify = true;
      _message = null;
    });

    try {
      HapticFeedback.selectionClick();
      // 2. 发起请求
      await _api.sendEmailVerify(email, isForget: _mode == AuthMode.reset ? 1 : 0);

      // 3. 请求成功，开始倒计时
      if (mounted) {
        setState(() {
          _message = AppLocalizations.of(context)?.sendCode ??
              'Verification code sent';
          _isSendingVerify = false;
        });
        _startCountdown();
      }
    } catch (e) {
      // 4. 请求失败，恢复状态
      if (mounted) {
        final msg = e is V2BoardApiException ? e.message : e.toString();
        setState(() {
          _message = '$msg';
          _isSendingVerify = false;
        });
      }
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() => _countdown = 60);

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_countdown <= 1) {
        timer.cancel();
        if (mounted) setState(() => _countdown = 0);
      } else {
        if (mounted) setState(() => _countdown--);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: context.appPalette.background,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: context.appPalette.background,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: context.appPalette.background,
        body: Stack(
          children: [
            // 0. 纯黑底层 (确保无闪烁)
            Positioned.fill(
                child: Container(color: context.appPalette.background)),
            // 1. Dynamic Background (Fade In to match Splash's blackness)
            Positioned.fill(
              child: FadeTransition(
                opacity: CurvedAnimation(
                  parent: _enterController,
                  curve: Curves.easeIn,
                ),
                child: const AnimatedMeshBackground(child: SizedBox.expand()),
              ),
            ),

            // Content
            LayoutBuilder(
              builder: (context, constraints) {
                final isKeyboardOpen =
                    MediaQuery.of(context).viewInsets.bottom > 0;
                return SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 24,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                            child: SizedBox(height: isKeyboardOpen ? 24 : 48),
                          ),
                          // Logo / Header
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: isKeyboardOpen ? 32 : 48,
                            height: isKeyboardOpen ? 32 : 48,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.asset(
                                'assets/icons/app_icon.png',
                                fit: BoxFit.cover,
                              ),
                            ),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                            child: SizedBox(height: isKeyboardOpen ? 8 : 16),
                          ),
                          AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 200),
                            style: TextStyle(
                              fontFamily: 'Roboto',
                              fontSize: isKeyboardOpen ? 24 : 32,
                              fontWeight: FontWeight.bold,
                              color: context.appPalette.textPrimary,
                              letterSpacing: 2,
                            ),
                            child: Text('屿哥云'),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOut,
                            child: SizedBox(height: isKeyboardOpen ? 24 : 48),
                          ),

                          // Auth Card
                          GradientCard(
                            padding: const EdgeInsets.all(24),
                            child: AnimatedSize(
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeOutCubic,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 300),
                                    child: Text(
                                      _mode == AuthMode.reset
                                          ? (AppLocalizations.of(
                                                context,
                                              )?.resetPassword ??
                                              'Reset Password')
                                          : _mode == AuthMode.login
                                              ? (AppLocalizations.of(
                                                    context,
                                                  )?.welcomeBack ??
                                                  'Welcome Back')
                                              : (AppLocalizations.of(
                                                    context,
                                                  )?.createAccount ??
                                                  'Create Account'),
                                      key: ValueKey(_mode),
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color:
                                                context.appPalette.textPrimary,
                                          ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                  const SizedBox(height: 24),

                                  // Input Fields
                                  _buildTextField(
                                    controller: _emailController,
                                    label:
                                        AppLocalizations.of(context)?.email ??
                                            'Email',
                                    icon: Icons.email_outlined,
                                    keyboardType: TextInputType.emailAddress,
                                  ),
                                  const SizedBox(height: 16),
                                  if (_mode != AuthMode.login &&
                                      _mode != AuthMode.reset) ...[
                                    _buildTextField(
                                      controller: _inviteController,
                                      label:
                                          '${AppLocalizations.of(context)?.inviteCode ?? "Invite Code"} (${AppLocalizations.of(context)?.optional ?? "Optional"})',
                                      icon: Icons.card_giftcard,
                                    ),
                                    const SizedBox(height: 16),
                                  ],
                                  if (_mode != AuthMode.login) ...[
                                    _buildTextField(
                                      controller: _emailCodeController,
                                      label: AppLocalizations.of(
                                            context,
                                          )?.verificationCode ??
                                          'Verification Code',
                                      icon: Icons.verified_user_outlined,
                                      suffix: _buildCountdownButton(),
                                    ),
                                    const SizedBox(height: 16),
                                  ],
                                  _buildTextField(
                                    controller: _mode == AuthMode.reset
                                        ? _newPasswordController
                                        : _passwordController,
                                    label: _mode == AuthMode.reset
                                        ? (AppLocalizations.of(
                                              context,
                                            )?.newPassword ??
                                            'New Password')
                                        : (AppLocalizations.of(
                                              context,
                                            )?.password ??
                                            'Password'),
                                    icon: Icons.lock_outline,
                                    obscureText: true,
                                  ),

                                  const SizedBox(height: 32),

                                  // Submit Button
                                  if (_message != null)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 16,
                                      ),
                                      child: Text(
                                        _message!,
                                        style: TextStyle(
                                          color: context.appPalette.accentWarm,
                                          fontSize: 13,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ),

                                  SizedBox(
                                    height: 50,
                                    child: ElevatedButton(
                                      onPressed: _loading ? null : _submit,
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor:
                                            context.appPalette.accent,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        shadowColor: Colors.transparent,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                        ),
                                      ),
                                      child: _loading
                                          ? SizedBox(
                                              width: 24,
                                              height: 24,
                                              child: FluxLoader(
                                                size: 24,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .onPrimary,
                                              ),
                                            )
                                          : Text(
                                              _mode == AuthMode.reset
                                                  ? (AppLocalizations.of(
                                                        context,
                                                      )?.resetPassword ??
                                                      'Reset Password')
                                                  : _mode == AuthMode.login
                                                      ? (AppLocalizations.of(
                                                            context,
                                                          )?.login ??
                                                          'Login')
                                                      : (AppLocalizations.of(
                                                            context,
                                                          )?.register ??
                                                          'Register'),
                                              style: TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          const SizedBox(height: 24),

                          // Toggle Mode Buttons
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (_mode == AuthMode.reset)
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _mode = AuthMode.login),
                                  child: Text(
                                    AppLocalizations.of(context)?.backToLogin ??
                                        'Back to Login',
                                  ),
                                )
                              else ...[
                                TextButton(
                                  onPressed: () => setState(() {
                                    _mode = _mode == AuthMode.login
                                        ? AuthMode.register
                                        : AuthMode.login;
                                  }),
                                  child: Text(
                                    _mode == AuthMode.login
                                        ? (AppLocalizations.of(
                                              context,
                                            )?.noAccount ??
                                            "Don't have an account?")
                                        : (AppLocalizations.of(
                                              context,
                                            )?.hasAccount ??
                                            'Already have an account?'),
                                    style: TextStyle(
                                      color: context.appPalette.accent,
                                    ),
                                  ),
                                ),
                                if (_mode == AuthMode.login) ...[
                                  // 在 Row 中是分割线，在 Wrap 中如果换行了，分割线可能不合适。
                                  // 这里做一个简单处理：如果空间足够，显示分割线；如果不够，可能也不太好判断。
                                  // 简化设计：去掉分割线，或者仅在同一行时显示。
                                  // 更好的方式是只用 spacing。
                                  // 为了保持原有设计感，我们尝试保留分割线，但作为 Wrap 的一部分。
                                  Container(
                                    width: 1,
                                    height: 12,
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    color: context.appPalette.border,
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => _mode = AuthMode.reset),
                                    child: Text(
                                      AppLocalizations.of(
                                            context,
                                          )?.forgotPassword ??
                                          'Forgot Password?',
                                      style: TextStyle(
                                        color: context.appPalette.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ],
                          ),
                          const SizedBox(height: 48),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 构建极简的验证码按钮
  Widget _buildCountdownButton() {
    final isCountingDown = _countdown > 0;
    final isBusy = isCountingDown || _isSendingVerify;

    // 核心内容，限定宽度防止挤压 hint
    Widget buttonContent = SizedBox(
      width: 90, // 足够放下"获取验证码"
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: _buildButtonContent(isCountingDown),
        ),
      ),
    );

    // 只有空闲状态才添加点击响应，其他状态完全透明于点击事件
    if (isBusy) {
      return buttonContent; // 不添加任何手势检测，自然不会拦截事件
    }

    return GestureDetector(onTap: _sendVerify, child: buttonContent);
  }

  Widget _buildButtonContent(bool isCountingDown) {
    // 1. 发送中状态 (Loading)
    if (_isSendingVerify) {
      return SizedBox(
        key: const ValueKey('loading'),
        width: 18,
        height: 18,
        child: FluxLoader(size: 18, color: context.appPalette.textSecondary),
      );
    }

    // 2. 倒计时状态
    if (isCountingDown) {
      return Text(
        '${_countdown}s',
        key: ValueKey('count_$_countdown'),
        style: TextStyle(
          color: context.appPalette.textSecondary,
          fontSize: 13,
          height: 1.0, // 紧凑行高，防止撑大
          fontWeight: FontWeight.w500, //稍微细一点
          // 去掉了 tabularFigures，因为用户觉得不好看
        ),
      );
    }

    // 3. 空闲状态
    return Text(
      '获取验证码',
      key: ValueKey('send'),
      style: TextStyle(
        color: context.appPalette.accent,
        fontSize: 13,
        height: 1.0,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool obscureText = false,
    TextInputType? keyboardType,
    Widget? suffix,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: context.appPalette.surfaceAlt.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border:
            Border.all(color: context.appPalette.border.withValues(alpha: 0.6)),
      ),
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        keyboardType: keyboardType,
        style: TextStyle(color: context.appPalette.textPrimary),
        decoration: InputDecoration(
          hintText: label,
          hintStyle: TextStyle(
            color: context.appPalette.textSecondary,
          ),
          prefixIcon:
              Icon(icon, color: context.appPalette.textSecondary, size: 20),
          suffixIcon: suffix,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          isDense: true,
        ),
      ),
    );
  }
}
