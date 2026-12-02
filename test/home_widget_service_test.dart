import 'package:flutter_test/flutter_test.dart';
import 'package:lume/data/services/home_widget_service.dart';
import 'package:lume/models/deck.dart';
import 'package:lume/models/flashcard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HomeWidgetService', () {
    test('updateWidgetData handles empty decks without errors', () async {
      await expectLater(
        HomeWidgetService.updateWidgetData(
          decks: [],
          streak: 5,
          todayStudied: 10,
        ),
        completes,
      );
    });

    test('updateWidgetData handles decks with cards without errors', () async {
      final deck = Deck(
        id: 'deck-1',
        name: 'Inglês Básico',
        cards: [
          Flashcard(
            id: 'card-1',
            front: 'What is your name?',
            back: 'Qual é o seu nome?',
            status: CardStatus.aRevisar,
          ),
        ],
      );

      await expectLater(
        HomeWidgetService.updateWidgetData(
          decks: [deck],
          streak: 12,
          todayStudied: 25,
        ),
        completes,
      );
    });

    test('requestPinWidget safely returns false when plugin is unavailable',
        () async {
      final result = await HomeWidgetService.requestPinWidget();
      expect(result, isFalse);
    });
  });
}
