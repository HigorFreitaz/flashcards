import 'dart:typed_data';

enum AiAttachmentKind { photo, pdf }

/// Arquivo real (foto ou PDF) selecionado pelo usuário para geração com IA.
class AiAttachment {
  const AiAttachment({
    required this.id,
    required this.name,
    required this.mimeType,
    required this.bytes,
    required this.kind,
  });

  final String id;
  final String name;
  final String mimeType;
  final Uint8List bytes;
  final AiAttachmentKind kind;

  int get sizeBytes => bytes.length;

  String get sizeLabel {
    if (sizeBytes < 1024) return '$sizeBytes B';
    final kb = sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
    return '${(kb / 1024).toStringAsFixed(1)} MB';
  }
}

/// Rascunho de cartão retornado pela IA antes de o usuário selecionar e salvar.
class GeneratedCardDraft {
  const GeneratedCardDraft({
    required this.tag,
    required this.front,
    required this.back,
    this.mediaCaption,
  });

  factory GeneratedCardDraft.fromJson(Map<String, dynamic> json) {
    return GeneratedCardDraft(
      tag: (json['tag'] as String? ?? 'CONCEITO').trim(),
      front: (json['front'] as String? ?? '').trim(),
      back: (json['back'] as String? ?? '').trim(),
      mediaCaption: json['mediaCaption'] as String?,
    );
  }

  final String tag;
  final String front;
  final String back;
  final String? mediaCaption;
}
