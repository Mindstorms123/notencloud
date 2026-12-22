import 'package:flutter_test/flutter_test.dart';
import 'package:notencloud/services/setup_link_parser.dart';

void main() {
  test('parses the setup URL from the complete shared message', () {
    const setupLink =
        'https://notencloud.example.org/?server=https%3A%2F%2Fcloud.example.org&folder=%2FNoten';
    const message =
        'Notencloud-Einrichtung für Musikverein:\n$setupLink\n\n'
        'Der Link trägt Server und Notenordner ein.';

    final parsed = SetupLinkParser.parse(message);

    expect(parsed.serverUrl, 'https://cloud.example.org');
    expect(parsed.rootFolder, '/Noten');
    expect(parsed.isSetupLink, isTrue);
  });

  test('parses legacy labeled server and folder text', () {
    final parsed = SetupLinkParser.parse(
      'Server: https://cloud.example.org\nNotenordner: /Noten',
    );

    expect(parsed.serverUrl, 'https://cloud.example.org');
    expect(parsed.rootFolder, '/Noten');
    expect(parsed.isSetupLink, isFalse);
  });

  test('continues to detect a standalone Nextcloud URL', () {
    final parsed = SetupLinkParser.parse('https://cloud.example.org');

    expect(parsed.serverUrl, 'https://cloud.example.org');
    expect(parsed.rootFolder, isNull);
    expect(parsed.isSetupLink, isFalse);
  });
}
