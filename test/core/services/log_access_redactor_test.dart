import 'package:arrmate/core/services/log_access_redactor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const hexKey = '0123456789abcdef0123456789abcdef';
  const infoHash = 'ABCDEF0123456789ABCDEF0123456789ABCDEF01';
  final redactor = LogAccessRedactor(
    const ['my secret/value', 'abc', 'Basic YWRtaW46Z3JlZW5ob3VzZQ=='],
    knownHosts: const ['media.example.org', 'radarr'],
  );

  group('LogAccessRedactor', () {
    const leaks = {
      'JSON fields': ('{"apiKey":"$hexKey","password":"hunter2"}', 'hunter2'),
      'escaped JSON fields': (r'{\"password\":\"hunter2\"}', 'hunter2'),
      'XML fields': ('<ApiKey>hunter2</ApiKey>', 'hunter2'),
      'quoted prose': ("Wrong password 'hunter2'", 'hunter2'),
      'headers': ('X-Api-Key: $hexKey', hexKey),
      'bare keys': ('Using key $hexKey', hexKey),
      'tracker passkeys': ('https://t.org/$hexKey/announce', hexKey),
      'UDP tracker passkeys': ('udp://t.org:69/$hexKey/announce', hexKey),
      'encoded passkeys': ('tr=https%3A%2F%2Ft.org%2F$hexKey%2Fa', hexKey),
      'magnet trackers': (
        'magnet:?xt=urn:btih:$infoHash&tr=http%3A%2F%2Ft.org%2Fhunter2',
        'hunter2',
      ),
      'proxy credentials': ('socks5://user:hunter2@10.0.0.1:1080', 'hunter2'),
      'Telegram tokens': (
        'https://api.telegram.org/bot123456789:AAEhBOweik6ad9r_QXMENQjcrGbqCr4K',
        'AAEhBOweik6ad9r',
      ),
      'webhook tokens': (
        'https://discord.com/api/webhooks/12/abcDEFghi-JKLmno_PQR0123456',
        'abcDEFghi',
      ),
      'signed tokens': (
        'token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.c2ln',
        'eyJzdWIiOiIxMjM0In0',
      ),
      'configured secrets': ('sent my secret/value today', 'secret/value'),
      'encoded configured secrets': ('k=my%20secret%2Fvalue', 'secret%2Fvalue'),
      'configured passwords': ('Login greenhouse rejected', 'greenhouse'),
      'configured hosts': ('No route to media.example.org', 'example.org'),
      'hosts with a port': ('Refused (sonarr.home.lan:8989)', 'home.lan'),
      'private addresses': ('Failed http://192.168.0.9:7878/x', '192.168.0.9'),
    };

    for (final MapEntry(key: name, value: (input, secret)) in leaks.entries) {
      test('should mask $name', () {
        expect(redactor.redact(input), isNot(contains(secret)));
      });
    }

    test('should keep what a debugging session needs', () {
      const kept = [
        'Import failed for /data/media/Some-Long_Movie_Name-2024-1080p/movie.mkv',
        'Grabbed $infoHash from the indexer',
        'Radarr rejected The.Matrix.1999.1080p.BluRay.x264-GROUP',
        'at NzbDrone.Core.Download.DownloadService.Fetch()',
        'Author "author": "Somebody"',
      ];

      expect(kept.map(redactor.redact), kept);
    });

    test('should keep the info hash of a magnet', () {
      expect(
        redactor.redact('magnet:?xt=urn:btih:$infoHash&dn=x&tr=y'),
        contains(infoHash),
      );
    });

    test('should ignore configured values too short to be secrets', () {
      expect(redactor.maskKnownSecrets('abc'), 'abc');
    });
  });
}
