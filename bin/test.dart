import 'dart:io';

void main() {
  final f = File('bbb.txt');
  f.copySync('ccc.txt');
}
