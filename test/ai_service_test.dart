import 'dart:convert';

import 'package:echowp_mail/ai_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Führt [run] gegen eine nachgebaute Claude API aus. Rückgabe: (Ergebnis, gesendete Anfrage).
Future<(T, Map<String, dynamic>)> _withApi<T>(
  List<Map<String, dynamic>> content,
  Future<T> Function(AiService ai) run, {
  String stop = 'end_turn',
}) async {
  late Map<String, dynamic> sent;
  final client = MockClient((req) async {
    sent = jsonDecode(req.body) as Map<String, dynamic>;
    return http.Response.bytes(utf8.encode(jsonEncode({'content': content, 'stop_reason': stop})), 200);
  });
  final result = await http.runWithClient(() => run(AiService()), () => client);
  return (result, sent);
}

Map<String, dynamic> _text(String t) => {'type': 'text', 'text': t};
const _thinking = {'type': 'thinking', 'thinking': '', 'signature': 'x'};

Matcher _fails(String part) =>
    throwsA(isA<AiException>().having((e) => e.message, 'message', contains(part)));

void main() {
  const model = 'claude-haiku-5-5';

  test('Antwortvorschläge: Denkblock wird übergangen, genug Platz für Nachdenken und Antwort', () async {
    final (list, sent) = await _withApi(
      [_thinking, _text('```json\n["Hallo A", "Hallo B", "Hallo C"]\n```')],
      (ai) => ai.replies('k', model, 'Mail', 'Jan'),
    );
    expect(list, ['Hallo A', 'Hallo B', 'Hallo C']);
    expect(sent['max_tokens'], 16000);
    expect(sent['output_config'], {'effort': 'low'});
  });

  test('Ordnervorschlag hat ebenfalls genug Platz', () async {
    final (folder, sent) = await _withApi(
      [_thinking, _text('{"folder": "Klarna"}')],
      (ai) => ai.suggestFolder('k', model, 'Mail', ['Klarna', 'Reise']),
    );
    expect(folder, 'Klarna');
    expect(sent['max_tokens'], 16000);
  });

  test('Eigenes Modell bekommt keine Aufwandsangabe', () async {
    final (_, sent) = await _withApi([_text('ok')], (ai) => ai.summarize('k', 'claude-haiku-4-5', 'Mail'));
    expect(sent.containsKey('output_config'), isFalse);
  });

  test('Leere, abgeschnittene, abgelehnte und kaputte Antworten werden verständlich gemeldet', () async {
    Future<void> polish(List<Map<String, dynamic>> c, String stop) =>
        _withApi(c, (ai) => ai.polish('k', model, 'Entwurf'), stop: stop);
    await expectLater(polish([_thinking], 'end_turn'), _fails('keine Antwort'));
    await expectLater(polish([_thinking], 'max_tokens'), _fails('abgeschnitten'));
    await expectLater(polish([_text('Hallo')], 'max_tokens'), _fails('abgeschnitten'));
    await expectLater(polish([], 'refusal'), _fails('abgelehnt'));
    await expectLater(
        _withApi([_text('["a" "b"]')], (ai) => ai.replies('k', model, 'Mail', 'Jan')), _fails('nicht lesbar'));
  });
}
