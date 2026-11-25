import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

import '../../models/deck.dart';
import '../../models/study_queue_item.dart';

/// Serviço responsável por atualizar os dados exibidos no Widget da tela inicial
/// do celular (Android AppWidget / iOS WidgetKit).
class HomeWidgetService {
  static const String androidWidgetProvider = 'LumeCardWidgetProvider';
  static const String iOSWidgetName = 'LumeCardWidget';

  /// Atualiza os dados do widget da tela inicial com o cartão do dia,
  /// quantidade de cartões pendentes hoje e a ofensiva (streak).
  static Future<void> updateWidgetData({
    required List<Deck> decks,
    required int streak,
    int todayStudied = 0,
  }) async {
    // Widgets da tela inicial são suportados em Android e iOS
    if (kIsWeb) return;

    try {
      final queue = StudyQueueItem.fromDecks(decks);
      final dueCount = queue.length;

      String cardQuestion = 'Tudo revisado por hoje! 🎉';
      String deckName = 'Meta diária';

      if (queue.isNotEmpty) {
        final item = queue.first;
        cardQuestion = item.card.front.trim();
        deckName = item.deckName.trim();
      }

      await Future.wait([
        HomeWidget.saveWidgetData<String>('card_question', cardQuestion),
        HomeWidget.saveWidgetData<String>('deck_name', deckName),
        HomeWidget.saveWidgetData<int>('due_count', dueCount),
        HomeWidget.saveWidgetData<int>('streak', streak),
        HomeWidget.saveWidgetData<int>('today_studied', todayStudied),
      ]);

      await HomeWidget.updateWidget(
        name: androidWidgetProvider,
        androidName: androidWidgetProvider,
        iOSName: iOSWidgetName,
      );
    } catch (e) {
      debugPrint('Erro ao atualizar widget da tela inicial: $e');
    }
  }
}
