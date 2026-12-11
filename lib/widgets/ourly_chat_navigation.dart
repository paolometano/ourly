import 'package:flutter/material.dart';

Future<T?> pushOurlyConversation<T>(
  BuildContext context,
  WidgetBuilder builder,
) => Navigator.of(context).push<T>(
  MaterialPageRoute<T>(builder: builder),
);
