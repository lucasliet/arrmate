import 'package:arrmate/core/services/assistant_knowledge_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AssistantKnowledgeService.loadRelevantExcerpts', () {
    final service = AssistantKnowledgeService();

    for (final question in [
      'Como importar do Jellyfin?',
      'How do I import from Jellyfin?',
      '¿Cómo importar desde Jellyfin?',
      'Como importar filmes do Jellyfin?',
      'How to import series from Jellyfin?',
      '¿Cómo importar películas desde Jellyfin?',
    ]) {
      test('retrieves Jellyfin import knowledge for $question', () async {
        final full = await service.loadRelevantSkills(question);
        final excerpts = await service.loadRelevantExcerpts(
          question,
          maxCharacters: 4500,
        );
        expect(full, contains('## Importar do Jellyfin'));
        expect(excerpts, contains('## Importar do Jellyfin'));
        final heading =
            question.contains('filmes') || question.contains('películas')
            ? '## Importar do Jellyfin — filmes que faltam no Radarr'
            : question.contains('series')
            ? '## Importar do Jellyfin — séries que faltam no Sonarr'
            : null;
        if (heading != null) {
          expect(full, contains(heading));
          expect(excerpts, contains(heading));
        }
      });
    }

    test('returns nothing without a budget', () async {
      expect(
        await service.loadRelevantExcerpts(
          'Como adicionar um filme?',
          maxCharacters: 0,
        ),
        isEmpty,
      );
    });

    test(
      'starts with the section whose heading matches the question',
      () async {
        final excerpts = await service.loadRelevantExcerpts(
          'Como deletar um filme da biblioteca?',
          maxCharacters: 4500,
        );

        expect(excerpts, startsWith('## Deletar filme da biblioteca'));
        expect(excerpts.length, lessThanOrEqualTo(4500));
        expect(excerpts, isNot(contains('name: movies')));
      },
    );

    test('never exceeds the budget, truncating the best section', () async {
      for (final budget in [120, 800, 2000]) {
        final excerpts = await service.loadRelevantExcerpts(
          'Detalhes do filme',
          maxCharacters: budget,
        );

        expect(excerpts, isNotEmpty);
        expect(excerpts.length, lessThanOrEqualTo(budget));
      }
    });

    test('falls back to general sections for unrelated questions', () async {
      final excerpts = await service.loadRelevantExcerpts(
        'xyz',
        maxCharacters: 1500,
      );

      expect(excerpts, isNotEmpty);
      expect(excerpts.length, lessThanOrEqualTo(1500));
    });
  });
}
