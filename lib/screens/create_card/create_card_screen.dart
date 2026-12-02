import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/deck_repository.dart';
import '../../models/ai_attachment.dart';
import '../../models/deck.dart';
import '../../models/flashcard.dart';
import '../../theme/lume_colors.dart';
import '../../theme/lume_metrics.dart';
import '../../viewmodels/create_card_view_model.dart';
import '../../widgets/buttons/lume_button.dart';
import '../../widgets/chips/lume_chip.dart';
import '../../widgets/feedback/lume_bottom_sheet.dart';
import '../../widgets/feedback/lume_toast.dart';
import '../../widgets/inputs/lume_text_field.dart';
import '../../widgets/navigation/lume_segmented_tabs.dart';
import '../deck/deck_form_screen.dart';

enum _EntryMode { type, ai }

enum _ResponseType { texto, duasOpcoes, quatroOpcoes }

enum _AiState { idle, loading, done }

const int _maxAttachments = 6;
const int _maxPhotos = 3;
const int _maxFileBytes = 10 * 1024 * 1024;

String _imageMimeFromName(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  return 'image/jpeg';
}

/// Cria um cartão novo (digitado ou gerado por IA), ou edita um existente
/// quando [editingCardId] é informado.
class CreateCardScreen extends StatelessWidget {
  const CreateCardScreen({super.key, required this.deckId, this.editingCardId});

  final String deckId;
  final String? editingCardId;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (ctx) => CreateCardViewModel(ctx.read<DeckRepository>(),
          editingCardId: editingCardId, originalDeckId: deckId),
      child: _CreateCardView(deckId: deckId, editingCardId: editingCardId),
    );
  }
}

class _CreateCardView extends StatefulWidget {
  const _CreateCardView({required this.deckId, this.editingCardId});

  final String deckId;
  final String? editingCardId;

  @override
  State<_CreateCardView> createState() => _CreateCardViewState();
}

class _CreateCardViewState extends State<_CreateCardView> {
  late String _targetDeckId = widget.deckId;
  late _EntryMode _mode =
      widget.editingCardId != null ? _EntryMode.type : _EntryMode.ai;

  final _frontController = TextEditingController();
  final _backController = TextEditingController();
  _ResponseType _responseType = _ResponseType.texto;
  final List<TextEditingController> _altControllers =
      List.generate(4, (_) => TextEditingController());
  int _correctIndex = 0;

  final ImagePicker _imagePicker = ImagePicker();
  final List<AiAttachment> _attachments = [];
  final _focusController = TextEditingController();
  int _desiredCardCount = 6;
  _AiState _aiState = _AiState.idle;
  bool _saving = false;
  List<GeneratedCardDraft> _generated = [];
  Set<int> _picked = {};

  Flashcard? get _editingCard =>
      context.read<CreateCardViewModel>().editingCard(widget.deckId);

  @override
  void initState() {
    super.initState();
    final card = _editingCard;
    if (card != null && card.id.isNotEmpty) {
      _frontController.text = card.front;
      if (card.hasOptions) {
        _responseType = card.options!.length == 2
            ? _ResponseType.duasOpcoes
            : _ResponseType.quatroOpcoes;
        for (var i = 0; i < card.options!.length; i++) {
          _altControllers[i].text = card.options![i];
        }
        _correctIndex = card.correctIndex ?? 0;
      } else {
        _backController.text = card.back;
      }
    } else {
      _frontController.text = '';
      _backController.text = '';
    }
  }

  @override
  void dispose() {
    _frontController.dispose();
    _backController.dispose();
    _focusController.dispose();
    for (final c in _altControllers) {
      c.dispose();
    }
    super.dispose();
  }

  int get _photoCount =>
      _attachments.where((a) => a.kind == AiAttachmentKind.photo).length;

  Future<void> _pickPhotoFromCamera() async {
    if (_attachments.length >= _maxAttachments) {
      showLumeToast(context, 'Máximo de $_maxAttachments anexos por vez.');
      return;
    }
    if (_photoCount >= _maxPhotos) {
      showLumeToast(context, 'Máximo de $_maxPhotos fotos por geração.');
      return;
    }
    try {
      final file = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 80,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > _maxFileBytes) {
        showLumeToast(context, 'A foto excede o limite de 10 MB.');
        return;
      }
      final name = file.name.isNotEmpty
          ? file.name
          : 'foto-${DateTime.now().millisecondsSinceEpoch}.jpg';
      setState(() {
        _attachments.add(
          AiAttachment(
            id: 'att-${DateTime.now().microsecondsSinceEpoch}',
            name: name,
            mimeType: _imageMimeFromName(name),
            bytes: bytes,
            kind: AiAttachmentKind.photo,
          ),
        );
      });
    } catch (_) {
      if (mounted) {
        showLumeToast(context, 'Não foi possível abrir a câmera.');
      }
    }
  }

  Future<void> _pickPhotosFromGallery() async {
    if (_attachments.length >= _maxAttachments) {
      showLumeToast(context, 'Máximo de $_maxAttachments anexos por vez.');
      return;
    }
    if (_photoCount >= _maxPhotos) {
      showLumeToast(context, 'Máximo de $_maxPhotos fotos por geração.');
      return;
    }
    try {
      final files = await _imagePicker.pickMultiImage(
        imageQuality: 80,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (files.isEmpty || !mounted) return;
      var skippedLimit = false;
      final added = <AiAttachment>[];
      var currentTotal = _attachments.length;
      var currentPhotos = _photoCount;
      for (final file in files) {
        if (currentTotal >= _maxAttachments || currentPhotos >= _maxPhotos) {
          skippedLimit = true;
          break;
        }
        final bytes = await file.readAsBytes();
        if (bytes.length > _maxFileBytes) {
          skippedLimit = true;
          continue;
        }
        final name = file.name.isNotEmpty
            ? file.name
            : 'imagem-${DateTime.now().millisecondsSinceEpoch}.jpg';
        added.add(
          AiAttachment(
            id: 'att-${DateTime.now().microsecondsSinceEpoch}-${added.length}',
            name: name,
            mimeType: _imageMimeFromName(name),
            bytes: bytes,
            kind: AiAttachmentKind.photo,
          ),
        );
        currentTotal++;
        currentPhotos++;
      }
      if (!mounted) return;
      if (added.isNotEmpty) {
        setState(() => _attachments.addAll(added));
      }
      if (skippedLimit) {
        showLumeToast(
          context,
          'Algumas imagens foram ignoradas (máx. $_maxPhotos fotos / 10 MB).',
        );
      }
    } catch (_) {
      if (mounted) {
        showLumeToast(context, 'Não foi possível acessar a galeria.');
      }
    }
  }

  Future<void> _pickPdf() async {
    if (_attachments.length >= _maxAttachments) {
      showLumeToast(context, 'Máximo de $_maxAttachments anexos por vez.');
      return;
    }
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      if (files.isEmpty || !mounted) return;
      var skipped = false;
      final added = <AiAttachment>[];
      var currentTotal = _attachments.length;
      for (final file in files) {
        if (currentTotal >= _maxAttachments) {
          skipped = true;
          break;
        }
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || bytes.length > _maxFileBytes) {
          skipped = true;
          continue;
        }
        added.add(
          AiAttachment(
            id: 'att-${DateTime.now().microsecondsSinceEpoch}-${added.length}',
            name: file.name,
            mimeType: 'application/pdf',
            bytes: bytes,
            kind: AiAttachmentKind.pdf,
          ),
        );
        currentTotal++;
      }
      if (!mounted) return;
      if (added.isNotEmpty) {
        setState(() => _attachments.addAll(added));
      }
      if (skipped) {
        showLumeToast(
          context,
          'Alguns PDFs foram ignorados (máx. $_maxAttachments anexos / 10 MB).',
        );
      }
    } catch (_) {
      if (mounted) {
        showLumeToast(context, 'Não foi possível selecionar o PDF.');
      }
    }
  }

  Future<void> _openDeckPicker(CreateCardViewModel viewModel) async {
    final decks = viewModel.decks;
    if (decks.isEmpty) {
      final newId = await Navigator.of(context).push<String>(
          MaterialPageRoute(builder: (_) => const DeckFormScreen()));
      if (newId != null && mounted) setState(() => _targetDeckId = newId);
      return;
    }

    final choice = await showLumeActionSheet(
      context,
      title: 'Salvar em',
      actions: [
        ...decks.map((d) =>
            LumeSheetAction(label: d.name, checked: d.id == _targetDeckId)),
        const LumeSheetAction(label: '+ Criar novo baralho'),
      ],
    );
    if (choice == null || !mounted) return;
    if (choice == decks.length) {
      final newId = await Navigator.of(context).push<String>(
          MaterialPageRoute(builder: (_) => const DeckFormScreen()));
      if (newId != null && mounted) setState(() => _targetDeckId = newId);
    } else {
      setState(() => _targetDeckId = decks[choice].id);
      showLumeToast(context, 'Salvando em ${decks[choice].shortName}');
    }
  }

  Future<void> _generate(CreateCardViewModel viewModel, Deck? targetDeck) async {
    final prompt = _focusController.text.trim();
    if (prompt.isEmpty && _attachments.isEmpty) {
      showLumeToast(
        context,
        'Adicione uma foto, um PDF ou digite o tema para gerar cartões.',
      );
      return;
    }

    setState(() => _aiState = _AiState.loading);
    try {
      final drafts = await viewModel.generateCardsWithAi(
        prompt: prompt,
        deckName: targetDeck?.name,
        cardCount: _desiredCardCount,
        attachments: List<AiAttachment>.unmodifiable(_attachments),
      );
      if (!mounted) return;
      setState(() {
        _generated = drafts;
        _picked = Set.of(List.generate(drafts.length, (i) => i));
        _aiState = _AiState.done;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _aiState = _AiState.idle);
      showLumeToast(context, error.toString());
    }
  }

  Future<void> _save(CreateCardViewModel viewModel, Deck? targetDeck) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (targetDeck == null) {
        showLumeToast(context, 'Crie um baralho antes de salvar.');
        return;
      }

      if (_mode == _EntryMode.ai) {
        if (_picked.isEmpty) {
          showLumeToast(context, 'Selecione pelo menos um cartão para salvar.');
          return;
        }
        final selected = _picked.toList()..sort();
        final cards = selected.map((i) {
          final g = _generated[i];
          return Flashcard(
            id: 'card-${DateTime.now().microsecondsSinceEpoch}-$i',
            front: g.front,
            back: g.back,
            type: CardType.text,
            mediaCaption: g.mediaCaption,
            aiGenerated: true,
          );
        }).toList();
        await viewModel.saveGeneratedCards(targetDeck.id, cards);
        if (!mounted) return;
        Navigator.of(context).pop();
        showLumeToast(context,
            '${selected.length} cartões salvos em ${targetDeck.shortName}');
        return;
      }

      final options = _responseType == _ResponseType.texto
          ? null
          : _altControllers
              .take(_responseType == _ResponseType.duasOpcoes ? 2 : 4)
              .map((c) => c.text)
              .toList();
      final editing = _editingCard;
      final card = Flashcard(
        id: editing != null && editing.id.isNotEmpty
            ? editing.id
            : 'card-${DateTime.now().microsecondsSinceEpoch}',
        front: _frontController.text.trim(),
        back: options == null
            ? _backController.text.trim()
            : options[_correctIndex],
        options: options,
        correctIndex: options == null ? null : _correctIndex,
        status: editing?.status ?? CardStatus.novo,
        suspended: editing?.suspended ?? false,
        aiGenerated: editing?.aiGenerated ?? false,
      );

      final wasEditing = editing != null && editing.id.isNotEmpty;
      await viewModel.saveTypedCard(targetDeck.id, card);
      if (!mounted) return;
      Navigator.of(context).pop();
      showLumeToast(
          context,
          wasEditing
              ? 'Cartão atualizado em ${targetDeck.shortName}'
              : 'Cartão salvo em ${targetDeck.shortName}');
    } catch (error) {
      if (mounted) showLumeToast(context, error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = context.watch<CreateCardViewModel>();
    final fontFamily = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    final targetDeck = viewModel.findDeck(_targetDeckId) ??
        (viewModel.decks.isNotEmpty ? viewModel.decks.first : null);
    final isEditing = widget.editingCardId != null;
    final showSaveAction =
        !(_mode == _EntryMode.ai && _aiState == _AiState.idle);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Center(
                child: Text(isEditing ? 'Editar cartão' : 'Novo cartão',
                    style: TextStyle(
                        fontFamily: fontFamily,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: context.lume.ink)),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: () => _openDeckPicker(viewModel),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        constraints: const BoxConstraints(minHeight: 60),
                        decoration: BoxDecoration(
                          color: context.lume.background,
                          border: Border.all(color: context.lume.outline),
                          borderRadius: BorderRadius.circular(LumeRadii.field),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                  color: context.lume.surface,
                                  borderRadius: BorderRadius.circular(13)),
                              alignment: Alignment.center,
                              child: Text(targetDeck?.initials ?? '??',
                                  style: TextStyle(
                                      fontFamily: fontFamily,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: context.lume.primary)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('SALVAR EM',
                                      style: TextStyle(
                                          fontFamily: fontFamily,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.9,
                                          color: context.lume.inkMuted)),
                                  const SizedBox(height: 3),
                                  Text(
                                      targetDeck?.name ??
                                          'Nenhum baralho selecionado',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontFamily: fontFamily,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: context.lume.ink)),
                                ],
                              ),
                            ),
                            Text('Trocar',
                                style: TextStyle(
                                    fontFamily: fontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: context.lume.primary)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    LumeSegmentedTabs<_EntryMode>(
                      options: const [_EntryMode.type, _EntryMode.ai],
                      labels: const ['Digitar', 'Gerar com IA'],
                      value: _mode,
                      onChanged: (m) => setState(() => _mode = m),
                    ),
                    const SizedBox(height: 22),
                    if (_mode == _EntryMode.type)
                      _TypeModeForm(
                        fontFamily: fontFamily,
                        frontController: _frontController,
                        backController: _backController,
                        responseType: _responseType,
                        onResponseTypeChanged: (t) => setState(() {
                          _responseType = t;
                          _correctIndex = 0;
                        }),
                        altControllers: _altControllers,
                        correctIndex: _correctIndex,
                        onCorrectIndexChanged: (i) =>
                            setState(() => _correctIndex = i),
                      )
                    else
                      _AiModeForm(
                        fontFamily: fontFamily,
                        aiState: _aiState,
                        generated: _generated,
                        picked: _picked,
                        onTogglePicked: (i) => setState(() =>
                            _picked.contains(i)
                                ? _picked.remove(i)
                                : _picked.add(i)),
                        onRegenerate: () => _generate(viewModel, targetDeck),
                        onEditInput: () =>
                            setState(() => _aiState = _AiState.idle),
                        attachments: _attachments,
                        onPickCamera: _pickPhotoFromCamera,
                        onPickGallery: _pickPhotosFromGallery,
                        onPickPdf: _pickPdf,
                        onRemoveAttachment: (id) => setState(() =>
                            _attachments.removeWhere((item) => item.id == id)),
                        desiredCardCount: _desiredCardCount,
                        onDesiredCardCountChanged: (count) =>
                            setState(() => _desiredCardCount = count),
                        focusController: _focusController,
                      ),
                  ],
                ),
              ),
            ),
            if (showSaveAction)
              SafeArea(
                minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                top: false,
                child: Row(
                  children: [
                    LumeButton(
                      label: 'Cancelar',
                      variant: LumeButtonVariant.secondary,
                      expand: false,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LumeButton(
                        label: _mode == _EntryMode.ai
                            ? (_aiState == _AiState.loading
                                ? 'Gerando cartões…'
                                : 'Salvar ${_picked.length} em ${targetDeck?.shortName ?? 'baralho'}')
                            : (isEditing
                                ? 'Salvar alterações'
                                : 'Salvar em ${targetDeck?.shortName ?? 'baralho'}'),
                        loading: _saving ||
                            (_mode == _EntryMode.ai &&
                                _aiState == _AiState.loading),
                        onPressed: (_mode == _EntryMode.ai &&
                                (_aiState == _AiState.loading ||
                                    _picked.isEmpty))
                            ? null
                            : () => _save(viewModel, targetDeck),
                      ),
                    ),
                  ],
                ),
              )
            else
              SafeArea(
                minimum: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                top: false,
                child: Row(
                  children: [
                    LumeButton(
                      label: 'Cancelar',
                      variant: LumeButtonVariant.secondary,
                      expand: false,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: LumeButton(
                        label: 'Gerar cartões',
                        icon: Icons.auto_awesome_rounded,
                        onPressed: () => _generate(viewModel, targetDeck),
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

class _TypeModeForm extends StatelessWidget {
  const _TypeModeForm({
    required this.fontFamily,
    required this.frontController,
    required this.backController,
    required this.responseType,
    required this.onResponseTypeChanged,
    required this.altControllers,
    required this.correctIndex,
    required this.onCorrectIndexChanged,
  });

  final String? fontFamily;
  final TextEditingController frontController;
  final TextEditingController backController;
  final _ResponseType responseType;
  final ValueChanged<_ResponseType> onResponseTypeChanged;
  final List<TextEditingController> altControllers;
  final int correctIndex;
  final ValueChanged<int> onCorrectIndexChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LumeFieldLabel('Frente'),
        _MultilineBox(
            controller: frontController,
            minHeight: 88,
            fontFamily: fontFamily,
            placeholder: 'Digite a pergunta ou frente do cartão'),
        const SizedBox(height: 20),
        const LumeFieldLabel('Tipo de resposta'),
        LumeSegmentedTabs<_ResponseType>(
          options: const [
            _ResponseType.texto,
            _ResponseType.duasOpcoes,
            _ResponseType.quatroOpcoes
          ],
          labels: const ['Texto', '2 opções', '4 opções'],
          value: responseType,
          onChanged: onResponseTypeChanged,
        ),
        const SizedBox(height: 20),
        if (responseType == _ResponseType.texto) ...[
          const LumeFieldLabel('Verso'),
          _MultilineBox(
              controller: backController,
              minHeight: 88,
              fontFamily: fontFamily,
              placeholder: 'Toque para escrever a resposta'),
        ] else ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('ALTERNATIVAS',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: context.lume.inkMuted)),
              Text('toque para marcar a correta',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 12,
                      color: context.lume.inkMuted)),
            ],
          ),
          const SizedBox(height: 10),
          ...List.generate(responseType == _ResponseType.duasOpcoes ? 2 : 4,
              (i) {
            final selected = correctIndex == i;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: () => onCorrectIndexChanged(i),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 58),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: selected
                        ? context.lume.surface
                        : context.lume.background,
                    border: Border.all(
                        color: selected
                            ? context.lume.primary
                            : context.lume.outline,
                        width: selected ? 1.5 : 1),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                            color: selected
                                ? context.lume.primary
                                : context.lume.surface,
                            borderRadius: BorderRadius.circular(9)),
                        alignment: Alignment.center,
                        child: Text(String.fromCharCode(65 + i),
                            style: TextStyle(
                                fontFamily: fontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: selected
                                    ? context.lume.background
                                    : context.lume.inkMuted)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: altControllers[i],
                          style: TextStyle(
                              fontFamily: fontFamily,
                              fontSize: 16,
                              color: context.lume.ink),
                          decoration: const InputDecoration(
                              isCollapsed: true, border: InputBorder.none),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ],
    );
  }
}

class _AiModeForm extends StatelessWidget {
  const _AiModeForm({
    required this.fontFamily,
    required this.aiState,
    required this.generated,
    required this.picked,
    required this.onTogglePicked,
    required this.onRegenerate,
    required this.onEditInput,
    required this.attachments,
    required this.onPickCamera,
    required this.onPickGallery,
    required this.onPickPdf,
    required this.onRemoveAttachment,
    required this.desiredCardCount,
    required this.onDesiredCardCountChanged,
    required this.focusController,
  });

  final String? fontFamily;
  final _AiState aiState;
  final List<GeneratedCardDraft> generated;
  final Set<int> picked;
  final ValueChanged<int> onTogglePicked;
  final VoidCallback onRegenerate;
  final VoidCallback onEditInput;
  final List<AiAttachment> attachments;
  final VoidCallback onPickCamera;
  final VoidCallback onPickGallery;
  final VoidCallback onPickPdf;
  final ValueChanged<String> onRemoveAttachment;
  final int desiredCardCount;
  final ValueChanged<int> onDesiredCardCountChanged;
  final TextEditingController focusController;

  @override
  Widget build(BuildContext context) {
    if (aiState == _AiState.loading) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _PulsingDot(),
              const SizedBox(width: 10),
              Text('Analisando seu material com IA…',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.lume.primary)),
            ],
          ),
          const SizedBox(height: 14),
          ...List.generate(
              3,
              (i) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child:
                        _ShimmerBlock(delay: Duration(milliseconds: i * 150)),
                  )),
        ],
      );
    }

    if (aiState == _AiState.done) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('${generated.length} cartões gerados',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: context.lume.ink)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: onEditInput,
                    child: Text('Editar material',
                        style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: context.lume.inkMuted)),
                  ),
                  TextButton(
                    onPressed: onRegenerate,
                    child: Text('Refazer',
                        style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: context.lume.primary)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          ...List.generate(generated.length, (i) {
            final g = generated[i];
            final isPicked = picked.contains(i);
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: () => onTogglePicked(i),
                child: Container(
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: context.lume.background,
                    border: Border.all(
                        color: isPicked
                            ? context.lume.accent
                            : context.lume.outline),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 22,
                            height: 22,
                            margin: const EdgeInsets.only(top: 2, right: 12),
                            decoration: BoxDecoration(
                              color: isPicked
                                  ? context.lume.primary
                                  : Colors.transparent,
                              border: Border.all(
                                  color: isPicked
                                      ? context.lume.primary
                                      : context.lume.outline,
                                  width: 1.5),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: isPicked
                                ? Icon(Icons.check_rounded,
                                    size: 14, color: context.lume.background)
                                : null,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(g.tag,
                                    style: TextStyle(
                                        fontFamily: fontFamily,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.9,
                                        color: context.lume.primary)),
                                const SizedBox(height: 6),
                                Text(g.front,
                                    style: TextStyle(
                                        fontFamily: fontFamily,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        height: 1.35,
                                        color: context.lume.ink)),
                                const SizedBox(height: 4),
                                Text(g.back,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontFamily: fontFamily,
                                        fontSize: 13,
                                        height: 1.4,
                                        color: context.lume.inkMuted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          decoration: BoxDecoration(
            color: context.lume.surface,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Anexe seu material',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: context.lume.ink)),
              const SizedBox(height: 4),
              Text(
                  'Envie fotos de anotações, livros, quadros ou arquivos PDF — ou apenas digite o tema abaixo.',
                  style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 13,
                      height: 1.45,
                      color: context.lume.inkMuted)),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _PickerTile(
                      icon: Icons.photo_camera_outlined,
                      label: 'Câmera',
                      fontFamily: fontFamily,
                      onTap: onPickCamera,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PickerTile(
                      icon: Icons.photo_library_outlined,
                      label: 'Galeria',
                      fontFamily: fontFamily,
                      onTap: onPickGallery,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PickerTile(
                      icon: Icons.picture_as_pdf_outlined,
                      label: 'PDF',
                      fontFamily: fontFamily,
                      onTap: onPickPdf,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (attachments.isNotEmpty) ...[
          const SizedBox(height: 12),
          ...attachments.map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                      color: context.lume.surface,
                      borderRadius: BorderRadius.circular(16)),
                  child: Row(
                    children: [
                      if (item.kind == AiAttachmentKind.photo)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            item.bytes,
                            width: 36,
                            height: 36,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                              width: 36,
                              height: 36,
                              color: context.lume.background,
                              alignment: Alignment.center,
                              child: Icon(Icons.image_outlined,
                                  size: 18, color: context.lume.ink),
                            ),
                          ),
                        )
                      else
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                              color: context.lume.background,
                              borderRadius: BorderRadius.circular(11)),
                          alignment: Alignment.center,
                          child: Icon(Icons.picture_as_pdf_outlined,
                              size: 18, color: context.lume.primary),
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontFamily: fontFamily,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: context.lume.ink)),
                            const SizedBox(height: 2),
                            Text(
                                '${item.kind == AiAttachmentKind.pdf ? 'PDF' : 'Foto'} · ${item.sizeLabel}',
                                style: TextStyle(
                                    fontFamily: fontFamily,
                                    fontSize: 12,
                                    color: context.lume.inkMuted)),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => onRemoveAttachment(item.id),
                        icon: Icon(Icons.close_rounded,
                            size: 18, color: context.lume.inkMuted),
                        tooltip: 'Remover anexo',
                      ),
                    ],
                  ),
                ),
              )),
        ],
        const SizedBox(height: 14),
        const LumeFieldLabel('Pedido ou foco'),
        _MultilineBox(
            controller: focusController,
            minHeight: 84,
            fontFamily: fontFamily,
            placeholder:
                'Ex.: "Crie cartões sobre mitose e meiose" ou "Foque nas fórmulas do PDF anexado".'),
        const SizedBox(height: 16),
        const LumeFieldLabel('Quantidade de cartões'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [4, 6, 10]
              .map(
                (count) => LumeChip(
                  label: '$count cartões',
                  selected: desiredCardCount == count,
                  onTap: () => onDesiredCardCountChanged(count),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _PickerTile extends StatelessWidget {
  const _PickerTile({
    required this.icon,
    required this.label,
    required this.fontFamily,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String? fontFamily;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.lume.background,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: context.lume.primary),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.lume.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MultilineBox extends StatelessWidget {
  const _MultilineBox(
      {required this.controller,
      required this.minHeight,
      required this.fontFamily,
      this.placeholder});

  final TextEditingController controller;
  final double minHeight;
  final String? fontFamily;
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(15),
      constraints: BoxConstraints(minHeight: minHeight),
      decoration: BoxDecoration(
        color: context.lume.background,
        border: Border.all(color: context.lume.outline),
        borderRadius: BorderRadius.circular(LumeRadii.field),
      ),
      child: TextField(
        controller: controller,
        minLines: 2,
        maxLines: 6,
        style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 17,
            height: 1.45,
            color: context.lume.ink),
        decoration: InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
          hintText: placeholder,
          hintStyle: TextStyle(
              fontFamily: fontFamily,
              fontSize: 17,
              height: 1.45,
              color: context.lume.inkMuted),
        ),
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot();

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 800))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 1.0, end: 0.35).animate(_controller),
      child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
              color: context.lume.primary, shape: BoxShape.circle)),
    );
  }
}

class _ShimmerBlock extends StatefulWidget {
  const _ShimmerBlock({required this.delay});

  final Duration delay;

  @override
  State<_ShimmerBlock> createState() => _ShimmerBlockState();
}

class _ShimmerBlockState extends State<_ShimmerBlock>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1300));

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.delay, () {
      if (mounted) _controller.repeat();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Container(
          height: 66,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              begin: Alignment(-1 + _controller.value * 2, 0),
              end: Alignment(1 + _controller.value * 2, 0),
              colors: [
                context.lume.surface,
                context.lume.background,
                context.lume.surface
              ],
            ),
          ),
        );
      },
    );
  }
}
