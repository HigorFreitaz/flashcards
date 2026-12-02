import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/settings_repository.dart';
import '../../data/services/biometric_service.dart';
import '../../data/services/home_widget_service.dart';
import '../../data/repositories/user_repository.dart';
import '../../data/repositories/progress_repository.dart';
import '../../data/repositories/challenge_repository.dart';
import '../../models/app_user.dart';
import '../../theme/lume_metrics.dart';
import '../../theme/lume_theme.dart';
import '../../viewmodels/settings_view_model.dart';
import '../../widgets/feedback/lume_bottom_sheet.dart';
import '../../widgets/buttons/lume_button.dart';
import '../../widgets/inputs/lume_switch.dart';
import '../../widgets/inputs/lume_text_field.dart';
import '../../widgets/feedback/lume_toast.dart';
import 'account_screen.dart';
import '../study/progress_history_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) => SettingsViewModel(
          ctx.read<UserRepository>(),
          ctx.read<SettingsRepository>(),
          ctx.read<ProgressRepository>(),
          ctx.read<ChallengeRepository>()),
      child: const _SettingsView(),
    );
  }
}

class _SettingsView extends StatelessWidget {
  const _SettingsView();

  Future<void> _confirmLogout(BuildContext context) async {
    final choice = await showLumeActionSheet(
      context,
      title: 'Sair da conta',
      actions: const [LumeSheetAction(label: 'Sair da conta', danger: true)],
    );
    if (choice != 0 || !context.mounted) return;
    final viewModel = context.read<SettingsViewModel>();
    try {
      await viewModel.logout();
    } catch (error) {
      if (context.mounted) showLumeToast(context, error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<SettingsViewModel>();
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 20),
            child: Text(
              'Ajustes',
              style: TextStyle(
                fontFamily: fontFamily,
                fontSize: 28,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: context.lume.ink,
              ),
            ),
          ),
          const LumeFieldLabel('Conta'),
          _AccountRow(
            user: viewModel.currentUser,
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const AccountScreen())),
          ),
          const SizedBox(height: LumeSpacing.section),
          ListTile(
              title: const Text('Histórico de estudo'),
              leading: const Icon(Icons.history),
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const ProgressHistoryScreen()))),
          ListTile(
              title: const Text('Fuso horário'),
              subtitle: Text(viewModel.timeZone),
              onTap: () async {
                final controller =
                    TextEditingController(text: viewModel.timeZone);
                final zone = await showDialog<String>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                            title: const Text('Fuso horário'),
                            content: TextField(
                                controller: controller,
                                decoration: const InputDecoration(
                                    hintText: 'America/Sao_Paulo')),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('Cancelar')),
                              TextButton(
                                  onPressed: () => Navigator.pop(
                                      ctx, controller.text.trim()),
                                  child: const Text('Salvar'))
                            ]));
                if (zone == null || !context.mounted) return;
                try {
                  await viewModel.setTimeZone(zone);
                } catch (error) {
                  if (context.mounted) showLumeToast(context, error.toString());
                }
              }),
          ListTile(
              title: const Text('Restaurar configurações'),
              leading: const Icon(Icons.settings_backup_restore),
              onTap: () async {
                final yes = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                            title:
                                const Text('Restaurar configurações padrão?'),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancelar')),
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Restaurar'))
                            ]));
                if (yes != true || !context.mounted) return;
                try {
                  await viewModel.resetSettings();
                } catch (error) {
                  if (context.mounted) showLumeToast(context, error.toString());
                }
              }),
          const LumeFieldLabel('Segurança'),
          _ToggleRow(
            title: 'Bloqueio por biometria',
            subtitle:
                'Peça digital ou Face ID toda vez que o app voltar do segundo plano.',
            value: viewModel.biometricLockEnabled,
            onChanged: (v) async {
              if (v) {
                final biometricService = context.read<BiometricService>();
                final canAuth = await biometricService.canAuthenticate();
                if (!canAuth) {
                  if (context.mounted) {
                    showLumeToast(
                        context,
                        'Biometria ou bloqueio de tela não disponível neste aparelho');
                  }
                  return;
                }
                final authenticated = await biometricService.authenticate(
                  localizedReason:
                      'Confirme sua biometria para ativar o bloqueio',
                );
                if (!authenticated) {
                  if (context.mounted) {
                    showLumeToast(
                        context, 'Não foi possível confirmar a autenticação');
                  }
                  return;
                }
              }
              viewModel.setBiometricLockEnabled(v);
              if (context.mounted) {
                showLumeToast(
                    context,
                    v
                        ? 'Bloqueio por biometria ativado'
                        : 'Bloqueio por biometria desativado');
              }
            },
          ),
          const SizedBox(height: LumeSpacing.section),
          const LumeFieldLabel('Aparência'),
          _ToggleRow(
            title: 'Tema escuro',
            subtitle: 'Troca a paleta clara pela escura em todo o app.',
            value: viewModel.isDarkMode,
            onChanged: (v) async {
              try {
                await viewModel.setDarkModeEnabled(v);
              } catch (error) {
                if (context.mounted) showLumeToast(context, error.toString());
              }
            },
          ),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
            const SizedBox(height: LumeSpacing.section),
            const LumeFieldLabel('Tela inicial'),
            _ActionRow(
              title: 'Adicionar widget à tela inicial',
              subtitle:
                  'Veja o cartão do dia e sua ofensiva direto na tela inicial do celular.',
              icon: Icons.widgets_outlined,
              onTap: () => _addHomeWidget(context),
            ),
          ],
          const SizedBox(height: LumeSpacing.section),
          LumeButton(
            label: 'Sair da conta',
            variant: LumeButtonVariant.danger,
            onPressed: () => _confirmLogout(context),
          ),
        ],
      ),
    );
  }

  Future<void> _addHomeWidget(BuildContext context) async {
    final pinned = await HomeWidgetService.requestPinWidget();
    if (!context.mounted) return;
    if (pinned) {
      showLumeToast(
        context,
        'Toque em "Adicionar" para fixar o widget na tela inicial.',
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Como adicionar o widget'),
        content: const Text(
          '1. Segure em um espaço vazio da tela inicial e toque em "Widgets".\n\n'
          '2. Em celulares Xiaomi/MIUI/HyperOS, toque em "Todos" (ou "Apps com vários widgets") e role até "Widgets do Android" no final da lista.\n\n'
          '3. Procure por "Lume" e arraste "Cartão do dia" para a tela inicial.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Entendi'),
          ),
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({required this.user, required this.onTap});

  final AppUser user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    return Material(
      color: context.lume.background,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: context.lume.outline),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                    color: context.lume.surface,
                    borderRadius: BorderRadius.circular(16)),
                alignment: Alignment.center,
                child: Text(
                  user.initials,
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: context.lume.primary),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontFamily: fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: context.lume.ink),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      user.email,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontFamily: fontFamily,
                          fontSize: 13,
                          color: context.lume.inkMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: context.lume.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow(
      {required this.title,
      required this.subtitle,
      required this.value,
      required this.onChanged});

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    return Material(
      color: context.lume.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: context.lume.ink)),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 13,
                            height: 1.4,
                            color: context.lume.inkMuted)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              LumeSwitch(
                  value: value, semanticLabel: title, onChanged: onChanged),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    return Material(
      color: context.lume.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: [
              Icon(icon, color: context.lume.primary, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: fontFamily,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: context.lume.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontFamily: fontFamily,
                        fontSize: 13,
                        height: 1.4,
                        color: context.lume.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: context.lume.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}
