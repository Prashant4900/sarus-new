import 'dart:io';

import 'package:sarus/sarus.dart';

void main() {
  final awesome = Awesome();
  stdout.writeln('awesome: ${awesome.isAwesome}');
}
