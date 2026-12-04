final _repeatedPhrase = RegExp(
  r'([\p{L}\p{N}]{1,24}?)(?:[ \t，,、]*\1){2,}',
  unicode: true,
);

String cleanTranscript(String text) {
  return text.replaceAllMapped(_repeatedPhrase, (match) => match[1]!).trim();
}
