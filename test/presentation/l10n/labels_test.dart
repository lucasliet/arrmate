import 'package:arrmate/core/extensions/date_extensions.dart';
import 'package:arrmate/core/l10n/app_locale.dart';
import 'package:arrmate/core/network/api_error.dart';
import 'package:arrmate/core/security/vault_key_store.dart';
import 'package:arrmate/core/services/file_dialog.dart';
import 'package:arrmate/core/utils/formatters.dart';
import 'package:arrmate/domain/models/models.dart';
import 'package:arrmate/presentation/l10n/labels.dart';
import 'package:arrmate/presentation/router/app_router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final en = appLocalizationsFor(const Locale('en'));
  final ptBR = appLocalizationsFor(const Locale('pt', 'BR'));
  final es = appLocalizationsFor(const Locale('es'));

  group('localized labels', () {
    test('English matches the domain getters', () {
      for (final status in MovieStatus.values) {
        expect(status.localizedLabel(en), status.label);
      }
      for (final type in SeriesMonitorType.values) {
        expect(type.localizedLabel(en), type.label);
      }
      for (final status in TorrentStatus.values) {
        expect(status.localizedLabel(en), status.label);
      }
      for (final status in TorrentLinkStatus.values) {
        expect(status.localizedLabel(en), status.label);
        expect(status.localizedDescription(en), status.description);
      }
      for (final type in HistoryEventType.values) {
        expect(type.localizedLabel(en), type.label);
        expect(type.localizedTitle(en), type.title);
      }
      for (final priority in FilePriority.values) {
        expect(priority.localizedLabel(en), priority.label);
      }
      for (final tab in AppTab.values) {
        expect(tab.localizedLabel(en), tab.label);
      }
    });

    test('translates enum labels to pt_BR and es', () {
      expect(TorrentStatus.uploading.localizedLabel(ptBR), 'Semeando');
      expect(TorrentStatus.uploading.localizedLabel(es), 'Sembrando');
      expect(AppTab.settings.localizedLabel(ptBR), 'Configurações');
      expect(AppTab.settings.localizedLabel(es), 'Ajustes');
      expect(QueueStatus.downloading.localizedLabel(ptBR), 'Baixando');
      expect(QueueStatus.downloading.localizedLabel(es), 'Descargando');
    });

    test('season labels and formatters', () {
      const specials = Season(seasonNumber: 0, monitored: true);
      const third = Season(seasonNumber: 3, monitored: true);
      expect(specials.localizedLabel(en), specials.label);
      expect(third.localizedLabel(en), third.label);
      expect(third.localizedLabel(ptBR), 'Temporada 3');
      expect(formatSeasonNumberL10n(0, es), 'Especiales');
      expect(formatEpisodeNumberL10n(1, 5, en), 'Season 1, Episode 5');
      expect(formatEpisodeNumberL10n(1, 5, es, short: true), 'S01E05');
    });

    test('history description keeps the English sentence', () {
      final event = HistoryEvent.fromJson({
        'id': 1,
        'eventType': 'grabbed',
        'date': '2024-01-01T00:00:00Z',
        'movieId': 10,
        'quality': {
          'quality': {'id': 1, 'name': 'Bluray-1080p'},
        },
        'data': {'indexer': 'Nyaa', 'downloadClient': 'qBittorrent'},
      });
      expect(event.localizedDescription(en), event.description);
      expect(
        event.localizedDescription(ptBR),
        'Filme capturado de Nyaa e enviado para qBittorrent.',
      );
    });

    test('relative dates', () {
      final now = DateTime.now();
      expect(now.relativeDateL10n(en), 'Just now');
      final yesterday = now.subtract(const Duration(days: 1, hours: 1));
      expect(yesterday.relativeDateL10n(en), yesterday.relativeDate);
      expect(yesterday.relativeDateL10n(es), 'Ayer');
      final months = now.subtract(const Duration(days: 65));
      expect(months.relativeDateL10n(en), months.relativeDate);
      expect(months.relativeDateL10n(ptBR), 'há 2 meses');
    });
  });

  group('describeError', () {
    test('explains a credential vault that could not be opened', () {
      expect(
        describeError(const VaultKeyUnavailable(), en),
        'The credential vault could not be opened, so this change was not saved. Try again.',
      );
      expect(
        describeError(const VaultKeyUnavailable(), ptBR),
        contains('cofre de credenciais'),
      );
      expect(
        describeError(const VaultKeyUnavailable(), es),
        contains('almacén de credenciales'),
      );
    });

    test('explains a system without a file dialog', () {
      expect(
        describeError(const FileDialogUnavailableError(), ptBR),
        contains('janela de arquivos do sistema não está disponível'),
      );
    });

    test('translates built-in API error messages', () {
      expect(
        describeError(const ConnectionError(), en),
        const ConnectionError().message,
      );
      expect(
        describeError(const TimeoutError(), ptBR),
        'A solicitação expirou. Tente novamente.',
      );
      expect(
        describeError(const InvalidUrlError('foo'), es),
        'URL no válida: foo',
      );
      expect(
        describeError(const UnknownApiError('Request cancelled'), es),
        'Solicitud cancelada',
      );
    });

    test('explains a blocked cross-origin qBittorrent in every language', () {
      // Given
      const error = BrowserCrossOriginBlockedError();

      // When
      final english = describeError(error, en);
      final portuguese = describeError(error, ptBR);
      final spanish = describeError(error, es);

      // Then
      expect(english, en.errorQbittorrentBrowserCrossOrigin);
      expect(english, error.message);
      expect(portuguese, ptBR.errorQbittorrentBrowserCrossOrigin);
      expect(spanish, es.errorQbittorrentBrowserCrossOrigin);
    });

    test('explains a browser session that was not kept instead of blaming '
        'the API key', () {
      // Given
      const error = BrowserSessionUnavailableError();

      // When
      final english = describeError(error, en);
      final portuguese = describeError(error, ptBR);
      final spanish = describeError(error, es);

      // Then
      expect(english, en.errorQbittorrentBrowserSession);
      expect(english, error.message);
      expect(english, isNot(en.errorUnauthorized));
      expect(portuguese, ptBR.errorQbittorrentBrowserSession);
      expect(spanish, es.errorQbittorrentBrowserSession);
    });

    group('raw DioException', () {
      DioException dio(DioExceptionType type, {int? status}) {
        final request = RequestOptions(
          path: 'http://192.168.1.10:8080/api/v2/torrents/delete',
        );
        return DioException(
          requestOptions: request,
          type: type,
          response: status == null
              ? null
              : Response<dynamic>(requestOptions: request, statusCode: status),
        );
      }

      test('translates the failure kind instead of dumping the exception', () {
        expect(
          describeError(dio(DioExceptionType.badResponse, status: 500), en),
          en.errorServer,
        );
        expect(
          describeError(dio(DioExceptionType.badResponse, status: 502), ptBR),
          ptBR.errorServer,
        );
        expect(
          describeError(dio(DioExceptionType.badResponse, status: 401), es),
          es.errorUnauthorized,
        );
        expect(
          describeError(dio(DioExceptionType.badResponse, status: 403), en),
          en.errorUnauthorized,
        );
        expect(
          describeError(dio(DioExceptionType.badResponse, status: 404), en),
          en.errorNotFound,
        );
        expect(
          describeError(dio(DioExceptionType.badResponse, status: 409), en),
          en.errorConflict,
        );
        expect(
          describeError(dio(DioExceptionType.badResponse), en),
          en.errorUnknown,
        );
        expect(
          describeError(dio(DioExceptionType.receiveTimeout), ptBR),
          ptBR.errorRequestTimedOut,
        );
        expect(
          describeError(dio(DioExceptionType.connectionError), es),
          es.errorConnectionFailed,
        );
        expect(
          describeError(dio(DioExceptionType.cancel), en),
          en.errorRequestCancelled,
        );
        expect(
          describeError(dio(DioExceptionType.unknown), en),
          en.errorUnknown,
        );
      });

      test('never leaks the request URL or the exception dump', () {
        final message = describeError(
          dio(DioExceptionType.badResponse, status: 500),
          en,
        );

        expect(message, isNot(contains('192.168.1.10')));
        expect(message, isNot(contains('DioException')));
        expect(message, isNot(contains('\n')));
      });
    });

    test('keeps server messages and other errors untouched', () {
      expect(describeError(const ServerError('Disk full'), ptBR), 'Disk full');
      expect(describeError(StateError('boom'), es), 'Bad state: boom');
    });
  });
}
