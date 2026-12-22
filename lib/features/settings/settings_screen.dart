import 'dart:convert';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/asset_precache.dart';
import '../../core/design.dart';
import '../../core/internal_page.dart';
import '../../core/notifications.dart';
import '../../core/route_surface.dart';
import '../../data/auth_state.dart';
import '../../data/providers.dart';
import '../../data/sync_engine.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool working = false;
  Future<void> run(Future<void> Function() action) async {
    if (working) return;
    setState(() => working = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        await dreamNotice(
          context,
          'DreamSpace',
          tr(
            ref.read(englishProvider),
            'Не удалось выполнить действие. Попробуй ещё раз.',
            'Could not complete the action. Please retry.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final en = ref.watch(englishProvider),
        settings = ref.watch(settingsProvider),
        controller = ref.read(settingsProvider.notifier);
    final auth = ref.watch(authProvider);
    final sync = ref.watch(syncStatusProvider).value ?? const SyncStatus();
    final hour = int.tryParse(settings['hour'] ?? '8') ?? 8,
        minute = int.tryParse(settings['minute'] ?? '0') ?? 0;
    Widget toggle(
      IconData icon,
      String title,
      String subtitle,
      bool value,
      ValueChanged<bool> changed, {
      Color? iconColor,
    }) => DreamSettingsRow(
      icon: icon,
      iconColor: iconColor,
      title: title,
      subtitle: subtitle,
      trailing: DreamGlassSwitch(
        label: title,
        value: value,
        onChanged: working ? null : changed,
      ),
    );
    return DreamInternalPage(
      title: tr(en, 'Настройки', 'Settings'),
      children: [
        Stack(
          children: [
            Positioned(
              right: -12,
              top: 0,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: .6,
                    child: Image.asset(
                      'assets/profile/dream_sphere.png',
                      width: 64,
                      height: 64,
                      cacheWidth: DreamImageCache.dreamSphereWidth,
                      gaplessPlayback: true,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 58, bottom: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(en, 'Твой DreamSpace', 'Your DreamSpace'),
                    style: display(24),
                  ),
                  const SizedBox(height: Rhythm.s),
                  Text(
                    tr(
                      en,
                      'Настрой пространство под себя',
                      'Make this space your own',
                    ),
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      color: InternalStyle.muted(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!en)
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Image.asset(
              'assets/profile/settings_handwritten_ru.png',
              height: 64,
              fit: BoxFit.contain,
              cacheHeight: DreamImageCache.settingsHandwrittenHeight,
              gaplessPlayback: true,
              semanticLabel: 'Маленькие настройки — большие сны',
            ),
          ),
        DreamSettingsSection(
          title: tr(en, 'Аккаунт и облако', 'Account & cloud'),
          icon: CupertinoIcons.person_crop_circle,
          children: [
            if (!auth.isAuthenticated)
              DreamSettingsRow(
                icon: CupertinoIcons.person_add,
                iconColor: Palette.lavender,
                title: tr(en, 'Войти или создать аккаунт', 'Sign in or create account'),
                subtitle: tr(
                  en,
                  'Синхронизация дневника, ИИ-толкование, персонажи и обложки',
                  'Cloud sync, AI interpretation, characters and dream covers',
                ),
                trailing: Icon(
                  CupertinoIcons.chevron_forward,
                  size: 14,
                  color: InternalStyle.muted(context),
                ),
                onTap: working ? null : () => context.push('/auth?from=settings'),
              )
            else ...[
              DreamSettingsRow(
                icon: CupertinoIcons.person_circle_fill,
                iconColor: Palette.lavender,
                title: auth.user!.displayName.isNotEmpty
                    ? auth.user!.displayName
                    : auth.user!.email,
                subtitle:
                    '${auth.user!.email} · ${tr(en, 'с', 'since')} ${formatDate(auth.user!.createdAt, en)}',
              ),
              DreamSettingsRow(
                icon: CupertinoIcons.arrow_2_circlepath,
                iconColor: sync.online ? Palette.mint : Palette.gold,
                title: tr(en, 'Синхронизация', 'Cloud sync'),
                subtitle: sync.syncing
                    ? tr(en, 'Синхронизирую с сервером…', 'Syncing with server…')
                    : !sync.online
                    ? tr(
                        en,
                        'Оффлайн · в очереди ${sync.pendingCount}',
                        'Offline · ${sync.pendingCount} pending',
                      )
                    : sync.pendingCount > 0
                    ? tr(
                        en,
                        'Ожидают отправки: ${sync.pendingCount}',
                        'Waiting to upload: ${sync.pendingCount}',
                      )
                    : tr(en, 'Все сны синхронизированы', 'All dreams synced'),
                trailing: sync.syncing
                    ? const CupertinoActivityIndicator()
                    : Icon(
                        CupertinoIcons.refresh,
                        size: 16,
                        color: InternalStyle.accent(context),
                      ),
                onTap: working
                    ? null
                    : () => run(() async {
                        await ref.read(syncEngineProvider).syncNow();
                      }),
              ),
              DreamSettingsRow(
                icon: CupertinoIcons.square_arrow_right,
                title: tr(en, 'Выйти из аккаунта', 'Sign out'),
                onTap: working ? null : _signOut,
              ),
              DreamSettingsRow(
                icon: CupertinoIcons.person_badge_minus,
                title: tr(en, 'Удалить аккаунт', 'Delete account'),
                destructive: true,
                onTap: working ? null : _deleteAccount,
              ),
            ],
            DreamSettingsRow(
              icon: CupertinoIcons.globe,
              iconColor: Palette.blue,
              title: tr(en, 'Адрес сервера', 'Server URL'),
              subtitle: auth.serverUrl.isEmpty
                  ? tr(en, 'Не задан', 'Not set')
                  : auth.serverUrl,
              trailing: Icon(
                CupertinoIcons.chevron_forward,
                size: 14,
                color: InternalStyle.muted(context),
              ),
              onTap: working ? null : _editServerUrl,
            ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        DreamSettingsSection(
          title: tr(en, 'Утренний ритуал', 'Morning ritual'),
          icon: CupertinoIcons.sunrise,
          children: [
            toggle(
              CupertinoIcons.bell,
              tr(en, 'Напомнить записать сон', 'Morning reminder'),
              tr(
                en,
                'Мягкое напоминание после пробуждения',
                'A gentle nudge after waking',
              ),
              settings['reminder'] == 'true',
              (v) => run(() async {
                if (v) {
                  final ok = await reminders.schedule(hour, minute, en: en);
                  if (!ok) {
                    if (context.mounted) {
                      await dreamNotice(
                        context,
                        tr(en, 'Уведомления', 'Notifications'),
                        tr(
                          en,
                          'Разреши уведомления DreamSpace в настройках устройства, чтобы получать напоминания.',
                          'Allow DreamSpace notifications in device settings to receive reminders.',
                        ),
                      );
                    }
                    return;
                  }
                } else {
                  await reminders.cancel();
                }
                await controller.set('reminder', '$v');
              }),
              iconColor: Palette.gold,
            ),
            DreamSettingsRow(
              icon: CupertinoIcons.clock,
              iconColor: Palette.gold,
              title: tr(en, 'Время', 'Time'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
                    style: TextStyle(
                      color: InternalStyle.accent(context),
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    CupertinoIcons.chevron_forward,
                    size: 14,
                    color: InternalStyle.muted(context),
                  ),
                ],
              ),
              onTap: working
                  ? null
                  : () async {
                      final time = await dreamDatePicker(
                        context,
                        initial: DateTime(2026, 1, 1, hour, minute),
                        en: en,
                        mode: CupertinoDatePickerMode.time,
                      );
                      if (time == null || !mounted) return;
                      await run(() async {
                        if (settings['reminder'] == 'true') {
                          final ok = await reminders.schedule(
                            time.hour,
                            time.minute,
                            en: en,
                            request: false,
                          );
                          if (!ok) {
                            throw StateError(
                              'Notification permission unavailable',
                            );
                          }
                        }
                        await controller.set('hour', '${time.hour}');
                        await controller.set('minute', '${time.minute}');
                      });
                    },
            ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        DreamSettingsSection(
          title: tr(en, 'Ощущения', 'Experience'),
          icon: CupertinoIcons.sparkles,
          children: [
            toggle(
              CupertinoIcons.hand_draw,
              tr(en, 'Тактильный отклик', 'Haptics'),
              tr(
                en,
                'Лёгкая вибрация при взаимодействии',
                'Gentle feedback as you interact',
              ),
              settings['haptics'] != 'false',
              (v) => run(() => controller.set('haptics', '$v')),
              iconColor: Palette.mint,
            ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        DreamSettingsSection(
          title: tr(en, 'Обработка снов', 'Dream processing'),
          icon: CupertinoIcons.sparkles,
          children: [
            DreamSettingsRow(
              icon: CupertinoIcons.cloud_upload,
              iconColor: const Color(0xff9c8bf5),
              title: tr(en, 'ИИ-обработка на сервере', 'Server AI processing'),
              subtitle: tr(
                en,
                'Расшифровка голоса, толкование сна, распределение персонажей и генерация обложек',
                'Voice transcription, dream interpretation, character matching and cover generation',
              ),
              trailing: DreamGlassSwitch(
                label: tr(en, 'ИИ-обработка на сервере', 'Server AI processing'),
                value: settings['serverProcessing'] != 'false',
                onChanged: working
                    ? null
                    : (v) => run(() => controller.set('serverProcessing', '$v')),
              ),
            ),
            if (settings['serverProcessing'] == 'false')
              Padding(
                padding: const EdgeInsets.fromLTRB(14, Rhythm.s, 14, Rhythm.m),
                child: Text(
                  tr(
                    en,
                    'Выключено: сны хранятся локально, ИИ-анализ и генерация обложек не запускаются.',
                    'Off: dreams stay local only; AI analysis and cover generation will not run.',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: InternalStyle.muted(context),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        DreamSettingsSection(
          title: tr(en, 'Данные', 'Your data'),
          icon: CupertinoIcons.archivebox,
          children: [
            DreamSettingsRow(
              icon: CupertinoIcons.square_arrow_up,
              iconColor: Palette.blue,
              title: tr(en, 'Экспортировать JSON', 'Export JSON'),
              trailing: Icon(
                CupertinoIcons.chevron_forward,
                size: 14,
                color: InternalStyle.muted(context),
              ),
              onTap: working ? null : () => export(false),
            ),
            DreamSettingsRow(
              icon: CupertinoIcons.doc_text,
              iconColor: Palette.blue,
              title: tr(en, 'Экспортировать Markdown', 'Export Markdown'),
              trailing: Icon(
                CupertinoIcons.chevron_forward,
                size: 14,
                color: InternalStyle.muted(context),
              ),
              onTap: working ? null : () => export(true),
            ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        DreamSettingsSection(
          title: tr(en, 'Очистка данных', 'Reset data'),
          icon: CupertinoIcons.trash,
          children: [
            DreamSettingsRow(
              icon: CupertinoIcons.moon,
              title: tr(en, 'Удалить примеры снов', 'Remove sample dreams'),
              destructive: true,
              onTap: working ? null : () => clear(true),
            ),
            DreamSettingsRow(
              icon: CupertinoIcons.trash,
              title: tr(en, 'Удалить все сны', 'Delete all dreams'),
              destructive: true,
              onTap: working ? null : () => clear(false),
            ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        DreamSettingsSection(
          children: [
            DreamSettingsRow(
              icon: CupertinoIcons.doc_plaintext,
              iconColor: InternalStyle.muted(context),
              title: tr(en, 'Лицензии', 'Licenses'),
              trailing: Icon(
                CupertinoIcons.chevron_forward,
                size: 14,
                color: InternalStyle.muted(context),
              ),
              onTap: () => Navigator.of(context).push(
                dreamPageRoute(context, const DreamLicensesPage()),
              ),
            ),
          ],
        ),
        const SizedBox(height: Rhythm.section),
        Center(child: Text('DreamSpace · 1.0.0', style: display(17))),
        const SizedBox(height: 6),
        Text(
          tr(
            en,
            'Маленькая вселенная внутри тебя',
            'A little universe within you',
          ),
          textAlign: TextAlign.center,
          style: TextStyle(color: InternalStyle.muted(context), fontSize: 13),
        ),
        if (working) const Center(child: CupertinoActivityIndicator()),
      ],
    );
  }

  Future<void> _signOut() async {
    final en = ref.read(englishProvider);
    if (!await confirm(
      context,
      en,
      tr(en, 'Выйти из аккаунта?', 'Sign out?'),
      tr(
        en,
        'Твои сны останутся на устройстве, но облачная синхронизация и ИИ остановятся до повторного входа.',
        'Your dreams stay on this device, while cloud sync and AI pause until you sign in again.',
      ),
    )) {
      return;
    }
    await run(() => ref.read(authProvider.notifier).logout());
  }

  Future<void> _deleteAccount() async {
    final en = ref.read(englishProvider);
    if (!await confirm(
      context,
      en,
      tr(en, 'Удалить аккаунт навсегда?', 'Delete account permanently?'),
      tr(
        en,
        'Аккаунт, все сны, персонажи и сгенерированные обложки будут безвозвратно удалены с сервера и с этого устройства.',
        'Your account, all dreams, characters and generated covers will be permanently deleted from the server and this device.',
      ),
    )) {
      return;
    }
    await run(() async {
      await ref.read(authProvider.notifier).deleteAccount();
      if (mounted) context.go('/auth');
    });
  }

  Future<void> _editServerUrl() async {
    final en = ref.read(englishProvider);
    final ctrl = TextEditingController(text: ref.read(authProvider).serverUrl);
    final next = await showCupertinoDialog<String>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text(tr(en, 'Адрес сервера', 'Server URL')),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: ctrl,
            autofocus: true,
            autocorrect: false,
            keyboardType: TextInputType.url,
            placeholder: 'https://api.your-domain.com',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr(en, 'Отмена', 'Cancel')),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(tr(en, 'Сохранить', 'Save')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next != null) {
      await run(() => ref.read(authProvider.notifier).setServerUrl(next));
    }
  }

  Future<void> clear(bool demoOnly) async {
    final en = ref.read(englishProvider);
    if (!await confirm(
      context,
      en,
      demoOnly
          ? tr(en, 'Удалить примеры?', 'Remove sample dreams?')
          : tr(en, 'Удалить все сны?', 'Delete all dreams?'),
      demoOnly
          ? tr(
              en,
              'Твои собственные записи останутся.',
              'Your personal entries will remain.',
            )
          : tr(
              en,
              'Все записи, связи и черновик будут удалены с устройства.',
              'All dreams, connections and the draft will be removed from this device.',
            ),
    )) {
      return;
    }
    await run(() => ref.read(repositoryProvider).clear(demoOnly: demoOnly));
  }

  Future<void> export(bool markdown) => run(() async {
    final dreams = await ref.read(repositoryProvider).all();
    final content = markdown
        ? '# DreamSpace\n\n${dreams.map((d) => '## ${d.title}\n${d.toJson()['date']}\n\n${d.description}\n\n${d.elements.map((e) => e.name).join(', ')}\n').join('\n---\n\n')}'
        : const JsonEncoder.withIndent('  ').convert({
            'formatVersion': 1,
            'exportedAt': DateTime.now().toUtc().toIso8601String(),
            'dreams': dreams.map((d) => d.toJson()).toList(),
          });
    final dir = await getTemporaryDirectory(),
        fileName = 'dreamspace_export.${markdown ? 'md' : 'json'}';
    final file = File('${dir.path}/$fileName');
    await file.writeAsString(content);
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        title: 'DreamSpace',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  });
}

class DreamLicensesPage extends StatefulWidget {
  const DreamLicensesPage({super.key});
  @override
  State<DreamLicensesPage> createState() => _DreamLicensesPageState();
}

class _DreamLicensesPageState extends State<DreamLicensesPage> {
  late final licenses = LicenseRegistry.licenses.toList();
  @override
  Widget build(BuildContext context) => DreamInternalPage(
      title: Localizations.localeOf(context).languageCode == 'ru'
          ? 'Лицензии'
          : 'Licenses',
      children: [
        FutureBuilder<List<LicenseEntry>>(
          future: licenses,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CupertinoActivityIndicator());
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in snapshot.data!) ...[
                  Text(entry.packages.join(', '), style: display(19)),
                  const SizedBox(height: Rhythm.m),
                  SelectableText(
                    entry.paragraphs.map((p) => p.text).join('\n\n'),
                    style: const TextStyle(fontSize: 14, height: 1.5),
                  ),
                  const SizedBox(height: Rhythm.section),
                ],
              ],
            );
          },
        ),
      ],
    );
}
