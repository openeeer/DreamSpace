import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../core/native_glass.dart';
import '../../data/api_client.dart';
import '../../data/auth_state.dart';
import '../../data/providers.dart';
import '../profile/profile_hero.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key, this.fromSettings = false});
  final bool fromSettings;

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  bool isRegister = true;
  bool obscure = true;
  bool showServerField = false;
  String? error;

  final nameCtrl = TextEditingController();
  final emailCtrl = TextEditingController();
  final passwordCtrl = TextEditingController();
  late final TextEditingController serverCtrl;

  @override
  void initState() {
    super.initState();
    final currentUrl = ref.read(authProvider).serverUrl;
    serverCtrl = TextEditingController(text: currentUrl);
    showServerField = currentUrl.isEmpty;
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    emailCtrl.dispose();
    passwordCtrl.dispose();
    serverCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final en = ref.read(englishProvider);
    final email = emailCtrl.text.trim();
    final password = passwordCtrl.text;
    final name = nameCtrl.text.trim();
    final serverUrl = serverCtrl.text.trim();

    if (serverUrl.isEmpty) {
      setState(
        () => error = tr(
          en,
          'Укажи адрес сервера DreamSpace (например, https://api.domain.com)',
          'Enter your DreamSpace server URL (e.g. https://api.domain.com)',
        ),
      );
      return;
    }
    if (!email.contains('@') || !email.contains('.')) {
      setState(
        () => error = tr(
          en,
          'Проверь формат электронной почты',
          'Please enter a valid email address',
        ),
      );
      return;
    }
    if (password.length < 8) {
      setState(
        () => error = tr(
          en,
          'Пароль должен быть не короче 8 символов',
          'Password must be at least 8 characters',
        ),
      );
      return;
    }

    dreamSelection(ref);
    setState(() => error = null);

    try {
      final ctrl = ref.read(authProvider.notifier);
      if (isRegister) {
        await ctrl.register(
          email: email,
          password: password,
          displayName: name.isEmpty ? email.split('@').first : name,
          serverUrlOverride: serverUrl,
        );
      } else {
        await ctrl.login(
          email: email,
          password: password,
          serverUrlOverride: serverUrl,
        );
      }
      if (!mounted) return;
      if (widget.fromSettings) {
        context.pop();
      } else {
        context.go('/home');
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => error = _localizeError(e, en));
    } catch (_) {
      if (!mounted) return;
      setState(
        () => error = tr(
          en,
          'Не удалось связаться с сервером. Проверь интернет и попробуй ещё раз.',
          'Could not reach server. Check your connection and try again.',
        ),
      );
    }
  }

  Future<void> _skip() async {
    dreamSelection(ref);
    await ref.read(authProvider.notifier).skipForNow();
    if (!mounted) return;
    if (widget.fromSettings) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  String _localizeError(ApiException e, bool en) {
    if (e.isNetworkError) {
      return tr(
        en,
        'Нет соединения с сервером. Можно пропустить сейчас и войти позже.',
        'Cannot reach the server right now. You can skip and sign in later.',
      );
    }
    switch (e.code) {
      case 'email_taken':
        return tr(
          en,
          'Эта почта уже зарегистрирована. Попробуй войти.',
          'This email is already registered. Try signing in.',
        );
      case 'invalid_credentials':
        return tr(
          en,
          'Неверная почта или пароль.',
          'Invalid email or password.',
        );
      case 'weak_password':
        return tr(
          en,
          'Пароль должен быть не короче 8 символов.',
          'Password must be at least 8 characters.',
        );
      case 'invalid_email':
        return tr(en, 'Некорректный формат почты.', 'Invalid email address.');
      case 'rate_limited':
        return tr(
          en,
          'Слишком много попыток. Подожди минуту.',
          'Too many attempts. Please wait a minute.',
        );
      default:
        return e.message;
    }
  }

  @override
  Widget build(BuildContext context) {
    final en = ref.watch(englishProvider);
    final auth = ref.watch(authProvider);
    final light = Theme.of(context).brightness == Brightness.light;
    final muted = InternalStyle.muted(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      child: Scaffold(
        body: Stack(
          children: [
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 300,
              child: ProfileLandscape(),
            ),
            SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Row(
                      children: [
                        if (widget.fromSettings)
                          DreamGlassAction(
                            label: tr(en, 'Назад', 'Back'),
                            icon: CupertinoIcons.back,
                            onPressed: () => context.pop(),
                          ),
                        const Spacer(),
                        if (!widget.fromSettings)
                          if (usesNativeGlass)
                            NativeGlassButton(
                              label: tr(en, 'Пропустить', 'Skip'),
                              glass: false,
                              onPressed: auth.busy ? null : _skip,
                            )
                          else
                            CupertinoButton(
                              onPressed: auth.busy ? null : _skip,
                              child: Text(
                                tr(en, 'Пропустить', 'Skip'),
                                style: TextStyle(
                                  fontFamily: uiFont,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: muted,
                                ),
                              ),
                            ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: Image.asset(
                                  'assets/profile/dream_sphere.png',
                                  width: 84,
                                  height: 84,
                                ),
                              ),
                              const SizedBox(height: Rhythm.m),
                              Text(
                                isRegister
                                    ? tr(
                                        en,
                                        'Создай своё\nпространство снов',
                                        'Create your\ndream space',
                                      )
                                    : tr(en, 'С возвращением', 'Welcome back'),
                                textAlign: TextAlign.center,
                                style: display(28),
                              ),
                              const SizedBox(height: Rhythm.s),
                              Text(
                                tr(
                                  en,
                                  'Синхронизация дневника, голосовой разбор и обложки для твоих снов',
                                  'Cloud sync, voice transcription, AI analysis and dream covers',
                                ),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                  color: muted,
                                ),
                              ),
                              const SizedBox(height: Rhythm.l),
                              DreamGlassSurface(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    CupertinoSlidingSegmentedControl<bool>(
                                      groupValue: isRegister,
                                      onValueChanged: (v) {
                                        if (auth.busy || v == null) return;
                                        dreamSelection(ref);
                                        setState(() {
                                          isRegister = v;
                                          error = null;
                                        });
                                      },
                                      children: {
                                        true: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          child: Text(
                                            tr(en, 'Регистрация', 'Sign up'),
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                        false: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          child: Text(
                                            tr(en, 'Вход', 'Sign in'),
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      },
                                    ),
                                    const SizedBox(height: Rhythm.l),
                                    if (isRegister) ...[
                                      _AuthField(
                                        controller: nameCtrl,
                                        placeholder: tr(
                                          en,
                                          'Как тебя называть?',
                                          'Display name',
                                        ),
                                        icon: CupertinoIcons.person,
                                        textInputAction: TextInputAction.next,
                                        enabled: !auth.busy,
                                      ),
                                      const SizedBox(height: Rhythm.m),
                                    ],
                                    _AuthField(
                                      controller: emailCtrl,
                                      placeholder: 'Email',
                                      icon: CupertinoIcons.mail,
                                      keyboardType: TextInputType.emailAddress,
                                      textInputAction: TextInputAction.next,
                                      enabled: !auth.busy,
                                    ),
                                    const SizedBox(height: Rhythm.m),
                                    _AuthField(
                                      controller: passwordCtrl,
                                      placeholder: tr(
                                        en,
                                        'Пароль (от 8 символов)',
                                        'Password (8+ chars)',
                                      ),
                                      icon: CupertinoIcons.lock,
                                      obscureText: obscure,
                                      textInputAction: TextInputAction.done,
                                      onSubmitted: (_) => _submit(),
                                      enabled: !auth.busy,
                                      suffix: CupertinoButton(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        onPressed: () =>
                                            setState(() => obscure = !obscure),
                                        child: Icon(
                                          obscure
                                              ? CupertinoIcons.eye
                                              : CupertinoIcons.eye_slash,
                                          size: 18,
                                          color: muted,
                                        ),
                                      ),
                                    ),
                                    if (showServerField) ...[
                                      const SizedBox(height: Rhythm.m),
                                      _AuthField(
                                        controller: serverCtrl,
                                        placeholder: tr(
                                          en,
                                          'Сервер (https://api.domain.com)',
                                          'Server URL (https://api.domain.com)',
                                        ),
                                        icon: CupertinoIcons.globe,
                                        keyboardType: TextInputType.url,
                                        enabled: !auth.busy,
                                      ),
                                    ] else
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: CupertinoButton(
                                          padding: const EdgeInsets.only(
                                            top: 6,
                                          ),
                                          onPressed: () => setState(
                                            () => showServerField = true,
                                          ),
                                          child: Text(
                                            tr(
                                              en,
                                              'Изменить сервер',
                                              'Change server',
                                            ),
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: muted,
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (error != null) ...[
                                      const SizedBox(height: Rhythm.m),
                                      Text(
                                        error!,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          color: Color(0xffff8a98),
                                          height: 1.35,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: Rhythm.l),
                                    DreamButton(
                                      label: isRegister
                                          ? tr(
                                              en,
                                              'Создать аккаунт',
                                              'Create account',
                                            )
                                          : tr(en, 'Войти', 'Sign in'),
                                      busy: auth.busy,
                                      onPressed: auth.busy ? null : _submit,
                                    ),
                                  ],
                                ),
                              ),
                              if (!widget.fromSettings) ...[
                                const SizedBox(height: Rhythm.m),
                                CupertinoButton(
                                  onPressed: auth.busy ? null : _skip,
                                  child: Text(
                                    tr(
                                      en,
                                      'Пропустить / войти позже',
                                      'Skip / sign in later',
                                    ),
                                    style: TextStyle(
                                      fontFamily: uiFont,
                                      fontSize: 15,
                                      color: muted,
                                    ),
                                  ),
                                ),
                                Text(
                                  tr(
                                    en,
                                    'Сны сохраняются на устройстве. Когда войдёшь, они автоматически синхронизируются.',
                                    'Dreams stay safely on your device and sync automatically once you sign in.',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: muted.withValues(alpha: .8),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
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

class _AuthField extends StatelessWidget {
  const _AuthField({
    required this.controller,
    required this.placeholder,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.onSubmitted,
    this.suffix,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String placeholder;
  final IconData icon;
  final bool obscureText, enabled;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffix;

  @override
  Widget build(BuildContext context) {
    final light = Theme.of(context).brightness == Brightness.light;
    final muted = InternalStyle.muted(context);
    return CupertinoTextField(
      controller: controller,
      enabled: enabled,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      autocorrect: false,
      placeholder: placeholder,
      placeholderStyle: TextStyle(
        color: muted.withValues(alpha: .75),
        fontSize: 15.5,
      ),
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurface,
        fontSize: 15.5,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      prefix: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Icon(icon, size: 18, color: muted),
      ),
      suffix: suffix,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: light
            ? Colors.black.withValues(alpha: .04)
            : Colors.white.withValues(alpha: .06),
        border: Border.all(
          color: light
              ? Colors.black.withValues(alpha: .08)
              : Colors.white.withValues(alpha: .10),
        ),
      ),
    );
  }
}
