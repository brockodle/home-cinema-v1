import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/subtitle_markup.dart';

void main() {
  const base = TextStyle(color: Colors.white, fontSize: 18);

  test('plain OCR line skips markup tree', () {
    final spans = subtitleSrtBlockToSpans('Jeg kan kun forestille mig.', base);
    expect(spans, hasLength(1));
    expect(spans.single, isA<TextSpan>());
    expect((spans.single as TextSpan).text, 'Jeg kan kun forestille mig.');
  });

  test('markup lines still parse tags', () {
    final spans = subtitleSrtBlockToSpans('<i>Hello</i>', base);
    expect(spans, isNotEmpty);
    final flat = spans.map((s) => (s as TextSpan).toPlainText()).join();
    expect(flat, contains('Hello'));
  });
}
