/// Returns the prefix ready for speech, keeping incomplete clauses until more
/// text arrives and avoiding a split inside a UTF-16 surrogate pair.
int assistantSpokenChunkLength(String text, {required bool complete}) {
  if (complete) return text.length;
  var split = -1;
  for (var i = 0; i < text.length; i++) {
    if ('。！？.!?；;\n'.contains(text[i])) split = i + 1;
    if ('，,'.contains(text[i]) && i >= 11) split = i + 1;
  }
  if (split < 0 && text.length >= 80) {
    split = 80;
    if (split < text.length &&
        text.codeUnitAt(split) >= 0xdc00 &&
        text.codeUnitAt(split) <= 0xdfff) {
      split--;
    }
  }
  return split;
}
