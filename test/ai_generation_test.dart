import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lume/data/repositories/challenge_repository.dart';
import 'package:lume/data/repositories/deck_repository.dart';
import 'package:lume/data/services/api_service.dart';
import 'package:lume/models/ai_attachment.dart';
import 'package:lume/models/challenge_history_entry.dart';
import 'package:lume/models/deck.dart';
import 'package:lume/models/flashcard.dart';
import 'package:lume/screens/challenge/challenge_screen.dart';
import 'package:lume/screens/create_card/create_card_screen.dart';
import 'package:lume/theme/lume_theme.dart';
import 'package:lume/viewmodels/challenge_view_model.dart';
import 'package:provider/provider.dart';

class _AiFakeApi extends ApiService {
  String? lastEndpoint;
  Map<String, String>? lastFields;
  List<http.MultipartFile>? lastFiles;
  final List<Map<String, dynamic>> savedCards = [];

  @override
  Future<dynamic> postMultipart(
    String endpoint, {
    Map<String, String> fields = const {},
    List<http.MultipartFile> files = const [],
    Duration timeout = const Duration(seconds: 60),
  }) async {
    lastEndpoint = endpoint;
    lastFields = fields;
    lastFiles = files;
    return {
      'cards': [
        {
          'tag': 'CONCEITO',
          'front': 'O que é ATP?',
          'back': 'Principal molécula de armazenamento de energia celular.',
          'mediaCaption': 'resumo.pdf',
        },
        {
          'tag': 'APLICAÇÃO',
          'front': 'Onde ocorre a respiração celular?',
          'back': 'Principalmente nas mitocôndrias.',
        },
      ],
    };
  }

  @override
  Future<dynamic> post(String endpoint, Map<String, dynamic> body) async {
    if (endpoint.endsWith('/cards/batch')) {
      final cards = (body['cards'] as List).cast<Map<String, dynamic>>();
      savedCards.addAll(cards);
      return [
        for (var i = 0; i < cards.length; i++)
          {...cards[i], 'id': 'saved-${i + 1}'},
      ];
    }
    if (endpoint.endsWith('/cards')) {
      savedCards.add(body);
      return {...body, 'id': 'saved-${savedCards.length}'};
    }
    return body;
  }
}

void main() {
  test('DeckRepository.generateCardsWithAi sends text, photo and pdf multipart',
      () async {
    final api = _AiFakeApi();
    final repo = DeckRepository(api);

    final photo = AiAttachment(
      id: '1',
      name: 'quadro.jpg',
      mimeType: 'image/jpeg',
      bytes: Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
      kind: AiAttachmentKind.photo,
    );
    final pdf = AiAttachment(
      id: '2',
      name: 'resumo.pdf',
      mimeType: 'application/pdf',
      bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
      kind: AiAttachmentKind.pdf,
    );

    final drafts = await repo.generateCardsWithAi(
      prompt: 'Resuma bioenergética',
      deckName: 'Biologia',
      cardCount: 10,
      attachments: [photo, pdf],
    );

    expect(api.lastEndpoint, '/ai/generate-cards');
    expect(api.lastFields?['prompt'], 'Resuma bioenergética');
    expect(api.lastFields?['deckName'], 'Biologia');
    expect(api.lastFields?['cardCount'], '10');
    expect(api.lastFiles?.length, 2);
    expect(api.lastFiles?[0].filename, 'quadro.jpg');
    expect(api.lastFiles?[1].filename, 'resumo.pdf');
    expect(drafts.length, 2);
    expect(drafts.first.front, 'O que é ATP?');
    expect(drafts.first.mediaCaption, 'resumo.pdf');
    repo.dispose();
  });

  testWidgets('CreateCardScreen generates cards with AI and saves selected',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _AiFakeApi();
    final repo = DeckRepository(api);
    repo.decks.add(Deck(id: 'deck-1', name: 'Biologia', cards: []));

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: repo,
        child: MaterialApp(
          theme: buildLumeTheme(brightness: Brightness.light),
          home: const CreateCardScreen(deckId: 'deck-1'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Câmera'), findsOneWidget);
    expect(find.text('Galeria'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Explique ATP e mitocôndria');
    await tester.tap(find.text('10 cartões'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Gerar cartões'));
    await tester.pumpAndSettle();

    expect(find.text('2 cartões gerados'), findsOneWidget);
    expect(find.text('O que é ATP?'), findsOneWidget);
    expect(api.lastFields?['cardCount'], '10');

    await tester.tap(find.text('Salvar 2 em Biologia'));
    await tester.pumpAndSettle();

    expect(api.savedCards.length, 2);
    expect(api.savedCards.first['aiGenerated'], isTrue);
    expect(repo.decks.first.cards.length, 2);
    repo.dispose();
  });

  test('ChallengeViewModel.queueFor follows AI-selected cardIds order', () {
    final api = _AiFakeApi();
    final deckRepo = DeckRepository(api);
    final challengeRepo = ChallengeRepository(api);
    deckRepo.decks.add(Deck(id: 'deck-1', name: 'Biologia', cards: [
      Flashcard(id: 'c-1', front: 'Primeira', back: 'A'),
      Flashcard(id: 'c-2', front: 'Segunda', back: 'B'),
      Flashcard(id: 'c-3', front: 'Terceira', back: 'C'),
    ]));
    final vm = ChallengeViewModel(deckRepo, challengeRepo);
    const aiChallenge = ChallengeHistoryEntry(
      id: 'ch-ai-1',
      week: 'IA',
      kind: 'ai',
      title: 'Resgate',
      detail: 'Foco nos erros',
      scorePercent: 0,
      success: false,
      targetCount: 2,
      deckIds: ['deck-1'],
      cardIds: ['c-3', 'c-1'],
    );

    final queue = vm.queueFor(aiChallenge);
    expect(queue.map((q) => q.card.id).toList(), ['c-3', 'c-1']);
    vm.dispose();
    deckRepo.dispose();
    challengeRepo.dispose();
  });

  testWidgets('ChallengeScreen creates an AI challenge on topic mode',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _AiChallengeFakeApi();
    final decks = DeckRepository(api);
    final challenges = ChallengeRepository(api);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: decks),
          ChangeNotifierProvider.value(value: challenges),
        ],
        child: MaterialApp(
          theme: buildLumeTheme(brightness: Brightness.light),
          home: const ChallengeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'SQL Joins');
    await tester.tap(find.text('5 perguntas'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Gerar desafio com IA'));
    await tester.pumpAndSettle();

    expect(api.lastChallengeBody?['mode'], 'topic');
    expect(api.lastChallengeBody?['prompt'], 'SQL Joins');
    expect(api.lastChallengeBody?['targetCount'], 5);
    expect(find.text('Sprint SQL'), findsWidgets);
    expect(find.text('Começar agora'), findsOneWidget);

    await tester.tap(find.text('Depois'));
    await tester.pumpAndSettle();

    expect(challenges.history.length, 1);
    expect(challenges.history.first.kind, 'ai');
    expect(decks.decks.length, 1);
    decks.dispose();
    challenges.dispose();
  });
}

class _AiChallengeFakeApi extends ApiService {
  Map<String, dynamic>? lastChallengeBody;
  final List<Map<String, dynamic>> _history = [];
  final List<Map<String, dynamic>> _decks = [];

  @override
  Future<dynamic> get(String endpoint) async {
    if (endpoint == '/challenges') {
      return {'joined': false, 'weeklyAnswered': 0, 'history': _history};
    }
    if (endpoint == '/decks') return _decks;
    return null;
  }

  @override
  Future<dynamic> post(String endpoint, Map<String, dynamic> body) async {
    if (endpoint == '/ai/generate-challenge') {
      lastChallengeBody = body;
      final created = {
        'id': 'ai-ch-1',
        'week': 'IA',
        'kind': 'ai',
        'status': 'active',
        'title': 'Sprint SQL',
        'detail': 'Domine JOINs em 5 perguntas.',
        'targetCount': 5,
        'answered': 0,
        'scorePercent': 0,
        'success': false,
        'deckIds': ['deck-ai-1'],
        'cardIds': ['card-ai-1'],
      };
      _history.insert(0, created);
      _decks.add({
        'id': 'deck-ai-1',
        'name': 'Desafio IA · SQL',
        'cards': [
          {
            'id': 'card-ai-1',
            'front': 'O que faz INNER JOIN?',
            'back': 'Retorna registros com correspondência nas duas tabelas.',
            'options': [
              'Retorna registros com correspondência nas duas tabelas.',
              'Apaga duplicatas',
              'Ordena linhas',
              'Cria índice',
            ],
            'correctIndex': 0,
            'aiGenerated': true,
          }
        ],
      });
      return {'challenge': created, 'createdDeckId': 'deck-ai-1'};
    }
    return body;
  }
}
