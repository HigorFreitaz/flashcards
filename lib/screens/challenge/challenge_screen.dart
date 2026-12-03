import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/challenge_repository.dart';
import '../../data/repositories/deck_repository.dart';
import '../../models/deck.dart';
import '../../models/challenge_history_entry.dart';
import '../../theme/lume_colors.dart';
import '../../theme/lume_metrics.dart';
import '../../viewmodels/challenge_view_model.dart';
import '../../widgets/buttons/lume_button.dart';
import '../../widgets/chips/lume_chip.dart';
import '../../widgets/navigation/lume_segmented_tabs.dart';
import '../../widgets/inputs/lume_switch.dart';
import '../../widgets/inputs/lume_text_field.dart';
import '../../widgets/feedback/lume_toast.dart';
import '../study/study_screen.dart';

enum _ChallengeTab { fromAI, own }

enum _AiChallengeMode { decks, topic }

class ChallengeScreen extends StatelessWidget {
  const ChallengeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) => ChallengeViewModel(
          ctx.read<DeckRepository>(), ctx.read<ChallengeRepository>()),
      child: const _ChallengeView(),
    );
  }
}

class _ChallengeView extends StatefulWidget {
  const _ChallengeView();

  @override
  State<_ChallengeView> createState() => _ChallengeViewState();
}

class _ChallengeViewState extends State<_ChallengeView> {
  _ChallengeTab _tab = _ChallengeTab.fromAI;
  _AiChallengeMode _aiMode = _AiChallengeMode.decks;
  final _aiPromptController = TextEditingController();
  final Set<String> _aiSelectedDecks = {};
  int _aiQuestionCount = 10;
  String _aiDeadline = '1 semana';

  final _nameController =
      TextEditingController(text: 'Sprint de véspera de prova');
  final Set<String> _selectedDecks = {};
  int _questionCount = 15;
  String _deadline = '1 semana';
  bool _weakCardsOnly = true;
  bool _busy = false;
  String? _editingId;

  @override
  void initState() {
    super.initState();
    final vm = context.read<ChallengeViewModel>();
    _selectedDecks.addAll(vm.decks.take(3).map((d) => d.id));
    if (!vm.hasAnyActiveCards) {
      _aiMode = _AiChallengeMode.topic;
    }
  }

  @override
  void dispose() {
    _aiPromptController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  int _deadlineToDays(String deadline) => deadline == '3 dias'
      ? 3
      : deadline == '1 mês'
          ? 30
          : 7;

  Future<void> _startChallenge(
      ChallengeViewModel vm, ChallengeHistoryEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final challenge = entry;
      if (!mounted) return;
      if (!challenge.active) {
        showLumeToast(context, 'Este desafio já foi encerrado.');
        return;
      }
      final queue = vm.queueFor(challenge);
      if (queue.isEmpty) {
        showLumeToast(context, 'Nenhum cartão disponível para este desafio.');
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => StudyScreen(
              queue: queue,
              sessionTitle: challenge.title,
              isChallenge: true,
              challengeId: challenge.id)));
    } catch (error) {
      if (mounted) showLumeToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _generateAiChallenge(ChallengeViewModel vm) async {
    if (_busy) return;
    final prompt = _aiPromptController.text.trim();
    if (_aiMode == _AiChallengeMode.topic && prompt.isEmpty) {
      showLumeToast(
        context,
        'Digite o tema para a IA criar perguntas inéditas.',
      );
      return;
    }
    if (_aiMode == _AiChallengeMode.decks && !vm.hasAnyActiveCards) {
      showLumeToast(
        context,
        'Sem cartões nos baralhos ainda. Use "Tema inédito" para gerar perguntas.',
      );
      return;
    }

    setState(() => _busy = true);
    ChallengeHistoryEntry? created;
    try {
      created = await vm.generateAiChallenge(
        mode: _aiMode == _AiChallengeMode.topic ? 'topic' : 'decks',
        prompt: prompt,
        targetCount: _aiQuestionCount,
        durationDays: _deadlineToDays(_aiDeadline),
        deckIds: _aiMode == _AiChallengeMode.decks
            ? _aiSelectedDecks.toList()
            : const [],
      );
      if (!mounted) return;
      _aiPromptController.clear();
    } catch (error) {
      if (mounted) showLumeToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }

    if (created == null || !mounted) return;
    final createdChallenge = created;
    final startNow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(createdChallenge.title),
        content: Text(
          '${createdChallenge.detail}\n\n'
          'Meta: ${createdChallenge.targetCount} perguntas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Depois'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Começar agora'),
          ),
        ],
      ),
    );
    if (startNow == true && mounted) {
      await _startChallenge(vm, createdChallenge);
    }
  }

  Future<void> _saveChallenge(ChallengeViewModel vm) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await vm.saveChallenge(
          id: _editingId,
          title: _nameController.text,
          targetCount: _questionCount,
          deckIds: _selectedDecks.toList(),
          durationDays: _deadlineToDays(_deadline),
          weakOnly: _weakCardsOnly);
      if (!mounted) return;
      setState(() {
        _editingId = null;
        _tab = _ChallengeTab.fromAI;
      });
      showLumeToast(context, 'Desafio salvo');
    } catch (error) {
      if (mounted) showLumeToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manage(
      ChallengeViewModel vm, ChallengeHistoryEntry entry, String action) async {
    if (action == 'edit') {
      setState(() {
        _editingId = entry.id;
        _nameController.text = entry.title;
        _selectedDecks
          ..clear()
          ..addAll(entry.deckIds);
        _questionCount = entry.targetCount;
        _weakCardsOnly = entry.weakOnly;
        _tab = _ChallengeTab.own;
      });
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(action == 'delete'
                    ? 'Excluir desafio?'
                    : 'Cancelar desafio?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Voltar')),
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Confirmar'))
                ]));
    if (confirmed != true || !mounted) return;
    try {
      if (action == 'delete') {
        await vm.delete(entry.id);
      } else {
        await vm.cancel(entry.id);
      }
    } catch (error) {
      if (mounted) showLumeToast(context, error.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<ChallengeViewModel>();
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Text(
                    'Desafios',
                    style: TextStyle(
                        fontFamily: fontFamily,
                        fontSize: 28,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.6,
                        color: context.lume.ink),
                  ),
                  if (viewModel.error != null)
                    ListTile(
                        title: Text(viewModel.error!),
                        trailing: TextButton(
                            onPressed: viewModel.refresh,
                            child: const Text('Tentar novamente'))),
                  ...viewModel.challengeHistory.map((entry) => Card(
                          child: ListTile(
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (entry.kind == 'ai') ...[
                              const SizedBox(width: 8),
                              const LumeBadge(label: 'IA', emphasis: true),
                            ],
                          ],
                        ),
                        subtitle: Text(
                            '${entry.answered}/${entry.targetCount} · ${entry.status} · ${entry.scorePercent}%'
                            '${entry.detail.isNotEmpty ? '\n${entry.detail}' : ''}'),
                        isThreeLine: entry.detail.isNotEmpty,
                        onTap: entry.active
                            ? () => _startChallenge(viewModel, entry)
                            : null,
                        trailing: PopupMenuButton<String>(
                            onSelected: (action) =>
                                _manage(viewModel, entry, action),
                            itemBuilder: (_) => [
                                  if (entry.active && entry.kind == 'custom')
                                    const PopupMenuItem(
                                        value: 'edit', child: Text('Editar')),
                                  if (entry.active)
                                    const PopupMenuItem(
                                        value: 'cancel',
                                        child: Text('Cancelar')),
                                  const PopupMenuItem(
                                      value: 'delete', child: Text('Excluir')),
                                ]),
                      ))),
                  const SizedBox(height: 18),
                  LumeSegmentedTabs<_ChallengeTab>(
                    options: const [_ChallengeTab.fromAI, _ChallengeTab.own],
                    labels: const ['Com IA', 'Criar meu'],
                    value: _tab,
                    onChanged: (t) => setState(() => _tab = t),
                  ),
                  const SizedBox(height: 20),
                  if (_tab == _ChallengeTab.fromAI)
                    _AiChallengeTab(
                      fontFamily: fontFamily,
                      mode: _aiMode,
                      onModeChanged: (m) => setState(() => _aiMode = m),
                      promptController: _aiPromptController,
                      decks: viewModel.decks,
                      hasAnyActiveCards: viewModel.hasAnyActiveCards,
                      selectedDecks: _aiSelectedDecks,
                      onToggleDeck: (id) => setState(() {
                        if (_aiSelectedDecks.contains(id)) {
                          _aiSelectedDecks.remove(id);
                        } else {
                          _aiSelectedDecks.add(id);
                        }
                      }),
                      questionCount: _aiQuestionCount,
                      onQuestionCountChanged: (v) =>
                          setState(() => _aiQuestionCount = v),
                      deadline: _aiDeadline,
                      onDeadlineChanged: (d) => setState(() => _aiDeadline = d),
                    )
                  else
                    _OwnChallengeTab(
                      fontFamily: fontFamily,
                      nameController: _nameController,
                      decks: viewModel.decks,
                      selectedDecks: _selectedDecks,
                      onToggleDeck: (id) => setState(() {
                        if (_selectedDecks.contains(id)) {
                          _selectedDecks.remove(id);
                        } else {
                          _selectedDecks.add(id);
                        }
                      }),
                      questionCount: _questionCount,
                      onQuestionCountChanged: (v) =>
                          setState(() => _questionCount = v),
                      deadline: _deadline,
                      onDeadlineChanged: (d) => setState(() => _deadline = d),
                      weakCardsOnly: _weakCardsOnly,
                      onWeakCardsOnlyChanged: (v) =>
                          setState(() => _weakCardsOnly = v),
                    ),
                ],
              ),
            ),
            SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              top: false,
              child: _tab == _ChallengeTab.fromAI
                  ? LumeButton(
                      label: _busy
                          ? 'Montando desafio com IA…'
                          : 'Gerar desafio com IA',
                      icon: Icons.auto_awesome_rounded,
                      loading: _busy,
                      onPressed: () => _generateAiChallenge(viewModel),
                    )
                  : LumeButton(
                      label: _editingId == null
                          ? 'Criar desafio com $_questionCount perguntas'
                          : 'Salvar desafio',
                      loading: _busy,
                      onPressed: () => _saveChallenge(viewModel),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiChallengeTab extends StatelessWidget {
  const _AiChallengeTab({
    required this.fontFamily,
    required this.mode,
    required this.onModeChanged,
    required this.promptController,
    required this.decks,
    required this.hasAnyActiveCards,
    required this.selectedDecks,
    required this.onToggleDeck,
    required this.questionCount,
    required this.onQuestionCountChanged,
    required this.deadline,
    required this.onDeadlineChanged,
  });

  final String? fontFamily;
  final _AiChallengeMode mode;
  final ValueChanged<_AiChallengeMode> onModeChanged;
  final TextEditingController promptController;
  final List<Deck> decks;
  final bool hasAnyActiveCards;
  final Set<String> selectedDecks;
  final ValueChanged<String> onToggleDeck;
  final int questionCount;
  final ValueChanged<int> onQuestionCountChanged;
  final String deadline;
  final ValueChanged<String> onDeadlineChanged;

  @override
  Widget build(BuildContext context) {
    final isTopic = mode == _AiChallengeMode.topic;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(LumeSpacing.cardPadding),
          decoration: BoxDecoration(
            color: context.lume.primary,
            borderRadius: BorderRadius.circular(LumeRadii.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('DESAFIO INTELIGENTE · IA',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: context.lume.background)),
              const SizedBox(height: 10),
              Text(
                  isTopic
                      ? 'Quiz inédito sobre qualquer tema'
                      : 'Treino focado nos seus pontos fracos',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 21,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: context.lume.background)),
              const SizedBox(height: 8),
              Text(
                  isTopic
                      ? 'Informe um assunto e a IA cria um baralho com perguntas de múltipla escolha e inicia seu desafio.'
                      : 'A IA analisa seus baralhos e erros recentes para montar um sprint personalizado com os cartões certos.',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 13.5,
                      height: 1.45,
                      color: context.lume.background)),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const LumeFieldLabel('Origem das perguntas'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            LumeChip(
              label: 'Dos meus baralhos',
              selected: mode == _AiChallengeMode.decks,
              onTap: () => onModeChanged(_AiChallengeMode.decks),
            ),
            LumeChip(
              label: 'Tema inédito',
              selected: mode == _AiChallengeMode.topic,
              onTap: () => onModeChanged(_AiChallengeMode.topic),
            ),
          ],
        ),
        if (!isTopic && decks.isNotEmpty) ...[
          const SizedBox(height: 18),
          LumeFieldLabel(selectedDecks.isEmpty
              ? 'Baralhos (todos incluídos)'
              : 'Baralhos filtrados (${selectedDecks.length})'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: decks
                .map((d) => LumeChip(
                      label: d.shortName,
                      selected: selectedDecks.contains(d.id),
                      onTap: () => onToggleDeck(d.id),
                    ))
                .toList(),
          ),
        ],
        if (!isTopic && !hasAnyActiveCards) ...[
          const SizedBox(height: 12),
          Text(
            'Você ainda não tem cartões ativos nos baralhos. Troque para "Tema inédito" para a IA gerar perguntas novas.',
            style: TextStyle(
              fontFamily: fontFamily,
              fontSize: 13,
              color: context.lume.inkMuted,
            ),
          ),
        ],
        const SizedBox(height: 18),
        LumeTextField(
          label: isTopic ? 'Tema do desafio' : 'Foco do desafio (opcional)',
          placeholder: isTopic
              ? 'Ex.: Revolução Francesa, SQL Joins, Verbos irregulares'
              : 'Ex.: Revisar o que mais errei esta semana',
          controller: promptController,
        ),
        const SizedBox(height: 18),
        const LumeFieldLabel('Quantidade de perguntas'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [5, 10, 15]
              .map((n) => LumeChip(
                    label: '$n perguntas',
                    selected: questionCount == n,
                    onTap: () => onQuestionCountChanged(n),
                  ))
              .toList(),
        ),
        const SizedBox(height: 18),
        const LumeFieldLabel('Prazo'),
        Wrap(
          spacing: 8,
          children: ['3 dias', '1 semana', '1 mês']
              .map((d) => LumeChip(
                    label: d,
                    selected: deadline == d,
                    onTap: () => onDeadlineChanged(d),
                  ))
              .toList(),
        ),
      ],
    );
  }
}

class _OwnChallengeTab extends StatelessWidget {
  const _OwnChallengeTab({
    required this.fontFamily,
    required this.nameController,
    required this.decks,
    required this.selectedDecks,
    required this.onToggleDeck,
    required this.questionCount,
    required this.onQuestionCountChanged,
    required this.deadline,
    required this.onDeadlineChanged,
    required this.weakCardsOnly,
    required this.onWeakCardsOnlyChanged,
  });

  final String? fontFamily;
  final TextEditingController nameController;
  final List<Deck> decks;
  final Set<String> selectedDecks;
  final ValueChanged<String> onToggleDeck;
  final int questionCount;
  final ValueChanged<int> onQuestionCountChanged;
  final String deadline;
  final ValueChanged<String> onDeadlineChanged;
  final bool weakCardsOnly;
  final ValueChanged<bool> onWeakCardsOnlyChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LumeTextField(label: 'Nome do desafio', controller: nameController),
        const SizedBox(height: 22),
        const LumeFieldLabel('Baralhos incluídos'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: decks
              .map((d) => LumeChip(
                    label: d.shortName,
                    selected: selectedDecks.contains(d.id),
                    onTap: () => onToggleDeck(d.id),
                  ))
              .toList(),
        ),
        const SizedBox(height: 22),
        const LumeFieldLabel('Perguntas'),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          decoration: BoxDecoration(
            color: context.lume.background,
            border: Border.all(color: context.lume.outline),
            borderRadius: BorderRadius.circular(LumeRadii.field),
          ),
          constraints: const BoxConstraints(minHeight: 62),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('$questionCount',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: context.lume.ink)),
              Row(
                children: [
                  LumeIconButton(
                      icon: Icons.remove_rounded,
                      semanticLabel: 'Menos perguntas',
                      filled: true,
                      size: 46,
                      onPressed: () => onQuestionCountChanged(
                          (questionCount - 5).clamp(5, 40).toInt())),
                  const SizedBox(width: 8),
                  LumeIconButton(
                      icon: Icons.add_rounded,
                      semanticLabel: 'Mais perguntas',
                      filled: true,
                      size: 46,
                      onPressed: () => onQuestionCountChanged(
                          (questionCount + 5).clamp(5, 40).toInt())),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        const LumeFieldLabel('Prazo'),
        Wrap(
          spacing: 8,
          children: ['3 dias', '1 semana', '1 mês']
              .map((d) => LumeChip(
                  label: d,
                  selected: deadline == d,
                  onTap: () => onDeadlineChanged(d)))
              .toList(),
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
              color: context.lume.surface,
              borderRadius: BorderRadius.circular(18)),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Só cartões que eu erro',
                        style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: context.lume.ink)),
                    const SizedBox(height: 3),
                    Text('Inclui somente cartões marcados para revisar',
                        style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 13,
                            color: context.lume.inkMuted)),
                  ],
                ),
              ),
              LumeSwitch(
                  value: weakCardsOnly,
                  semanticLabel: 'Só cartões que eu erro',
                  onChanged: onWeakCardsOnlyChanged),
            ],
          ),
        ),
      ],
    );
  }
}
