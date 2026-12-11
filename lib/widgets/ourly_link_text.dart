import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/ourly_chat.dart';

class OurlyLinkText extends StatefulWidget {
  const OurlyLinkText({super.key, required this.text, required this.style});
  final String text;
  final TextStyle style;

  @override
  State<OurlyLinkText> createState() => _OurlyLinkTextState();
}

class _OurlyLinkTextState extends State<OurlyLinkText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    final links = OurlyChat.linksIn(widget.text);
    final spans = <TextSpan>[];
    var offset = 0;
    for (final link in links) {
      if (link.start > offset) {
        spans.add(TextSpan(text: widget.text.substring(offset, link.start)));
      }
      final recognizer = TapGestureRecognizer()..onTap = () => _open(link.url);
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: link.url,
          style: widget.style.copyWith(
            color: Theme.of(context).colorScheme.primary,
            decoration: TextDecoration.underline,
          ),
          recognizer: recognizer,
        ),
      );
      offset = link.end;
    }
    if (offset < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(offset)));
    }
    return Text.rich(TextSpan(style: widget.style, children: spans));
  }

  Future<void> _open(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme)) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
