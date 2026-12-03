import 'package:flutter/foundation.dart';

import '../data/repositories/challenge_repository.dart';
import '../data/repositories/deck_repository.dart';
import '../models/challenge_history_entry.dart';
import '../models/deck.dart';
import '../models/flashcard.dart';
import '../models/study_queue_item.dart';

class ChallengeViewModel extends ChangeNotifier {
  ChallengeViewModel(this._deckRepository, this._challengeRepository) {
    _deckRepository.addListener(notifyListeners);
    _challengeRepository.addListener(notifyListeners);
  }

  final DeckRepository _deckRepository;
  final ChallengeRepository _challengeRepository;

  List<Deck> get decks => _deckRepository.decks;
  bool get hasAnyActiveCards =>
      decks.any((d) => d.cards.any((c) => !c.suspended));
  List<ChallengeHistoryEntry> get challengeHistory =>
      _challengeRepository.history;
  bool get challengeJoined => _challengeRepository.joined;

  Future<ChallengeHistoryEntry> joinChallenge() => _challengeRepository.join();

  String? get error => _challengeRepository.error;
  Future<void> refresh() => _challengeRepository.fetchChallenges();
  Future<void> saveChallenge(
          {String? id,
          required String title,
          required int targetCount,
          required List<String> deckIds,
          required int durationDays,
          required bool weakOnly}) =>
      _challengeRepository.save({
        'title': title,
        'targetCount': targetCount,
        'deckIds': deckIds,
        'durationDays': durationDays,
        'weakOnly': weakOnly,
      }, id: id);

  Future<ChallengeHistoryEntry> generateAiChallenge({
    required String mode,
    String prompt = '',
    int targetCount = 10,
    int durationDays = 7,
    List<String> deckIds = const [],
  }) async {
    final created = await _challengeRepository.generateAiChallenge(
      mode: mode,
      prompt: prompt,
      targetCount: targetCount,
      durationDays: durationDays,
      deckIds: deckIds,
    );
    if (mode == 'topic') {
      await _deckRepository.fetchDecks();
    }
    return created;
  }

  Future<void> cancel(String id) => _challengeRepository.cancel(id);
  Future<void> delete(String id) => _challengeRepository.delete(id);
  int get weeklyAnswered => _challengeRepository.weeklyAnswered;
  ChallengeHistoryEntry? get currentWeekly => challengeHistory
      .where((entry) =>
          entry.kind == 'weekly' &&
          entry.endsAt != null &&
          entry.endsAt!.isAfter(DateTime.now()))
      .firstOrNull;

  List<StudyQueueItem> queueFor(ChallengeHistoryEntry challenge) {
    final limit = (challenge.targetCount - challenge.answered).clamp(0, 1000);
    if (limit == 0) return const [];

    if (challenge.cardIds.isNotEmpty) {
      final cardMap = <String, StudyQueueItem>{};
      for (final deck in decks) {
        for (final card in deck.cards) {
          if (!card.suspended) {
            cardMap[card.id] = StudyQueueItem(
              deckId: deck.id,
              deckName: deck.name,
              card: card,
            );
          }
        }
      }
      final ordered = <StudyQueueItem>[];
      final pickedIds = <String>{};
      for (final id in challenge.cardIds) {
        final item = cardMap[id];
        if (item != null && pickedIds.add(id)) {
          ordered.add(item);
        }
        if (ordered.length >= limit) return ordered;
      }
      if (ordered.isNotEmpty) return ordered;
    }

    final source = decks.where((deck) =>
        challenge.kind == 'weekly' || challenge.deckIds.contains(deck.id));
    return source
        .expand((deck) => deck.cards
            .where((card) =>
                !card.suspended &&
                (!challenge.weakOnly || card.status == CardStatus.aRevisar))
            .map((card) => StudyQueueItem(
                deckId: deck.id, deckName: deck.name, card: card)))
        .take(limit)
        .toList();
  }

  @override
  void dispose() {
    _deckRepository.removeListener(notifyListeners);
    _challengeRepository.removeListener(notifyListeners);
    super.dispose();
  }
}
