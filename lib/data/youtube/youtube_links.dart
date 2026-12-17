final _playlistId = RegExp(
  r'^(?:LL|LM|VLLM|(?:PL|OLAK|RDCLAK|VL|UU|FL|RD)[A-Za-z0-9_-]{1,126})$',
);

String? extractYouTubePlaylistId(String input) {
  final value = input.trim();
  String? valid(String? id) =>
      id != null && _playlistId.firstMatch(id)?.end == id.length ? id : null;
  if (valid(value) case final id?) return id;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      !const {
        'youtube.com',
        'www.youtube.com',
        'm.youtube.com',
        'music.youtube.com',
        'youtu.be',
      }.contains(uri.host)) {
    return null;
  }
  try {
    final ids = uri.queryParametersAll['list'];
    return ids?.length == 1 ? valid(ids!.single) : null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}
