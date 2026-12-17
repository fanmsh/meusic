import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/constants/innertube_clients.dart';
import 'package:meusic/data/innertube/innertube_parser.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:meusic/data/models/track.dart';

JsonMap txt(String text) => {
  'runs': [
    {'text': text},
  ],
};
JsonMap browse(String id, String kind, {String? params}) => {
  'browseEndpoint': {
    'browseId': id,
    'params': ?params,
    'browseEndpointContextSupportedConfigs': {
      'browseEndpointContextMusicConfig': {'pageType': 'MUSIC_PAGE_TYPE_$kind'},
    },
  },
};
JsonMap watch(String id, [String type = 'ATV']) => {
  'watchEndpoint': {
    'videoId': id,
    'watchEndpointMusicSupportedConfigs': {
      'watchEndpointMusicConfig': {'musicVideoType': 'MUSIC_VIDEO_TYPE_$type'},
    },
  },
};
JsonMap cell(Object value) => {
  'musicResponsiveListItemFlexColumnRenderer': {'text': value},
};
JsonMap row(String id, String name, {bool artist = true}) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'flexColumns': [
      cell(txt(name)),
      if (artist)
        cell({
          'runs': [
            {
              'text': 'Singer',
              'navigationEndpoint': browse('UCsinger', 'ARTIST'),
            },
            {'text': ' • '},
            {'text': '3:05'},
          ],
        }),
    ],
  },
};
JsonMap twoRow(String id, String title, String kind) => {
  'musicTwoRowItemRenderer': {
    'title': txt(title),
    'navigationEndpoint': browse(id, kind),
  },
};
JsonMap carousel(String title, List<Object?> items) => {
  'musicCarouselShelfRenderer': {
    'header': {
      'musicCarouselShelfBasicHeaderRenderer': {'title': txt(title)},
    },
    'contents': items,
  },
};
JsonMap continuation(String token) => {
  'continuationItemRenderer': {
    'continuationEndpoint': {
      'continuationCommand': {'token': token},
    },
  },
};
JsonMap section(List<Object?> contents) => {
  'sectionListRenderer': {'contents': contents},
};

void main() {
  const parser = InnerTubeParser();

  test(
    'library playlist grid filters actions and normalizes duplicate IDs',
    () {
      final result = parser.libraryPlaylists(
        section([
          {
            'gridRenderer': {
              'items': [
                twoRow('VLLM', 'Liked Music', 'PLAYLIST'),
                twoRow('LM', 'Duplicate likes', 'PLAYLIST'),
                twoRow('VLPLmine', 'My playlist', 'PLAYLIST'),
                twoRow('VLPLAYLIST_CREATION', 'Create collection', 'PLAYLIST'),
                twoRow('PLaction', 'New playlist', 'PLAYLIST'),
                twoRow('MPREalbum', 'Just an album', 'ALBUM'),
                {
                  'musicNavigationButtonRenderer': {
                    'buttonText': txt('Action'),
                  },
                },
                continuation('playlist-page-2'),
              ],
            },
          },
        ]),
      );
      expect(result.shelves.single.items.map((item) => item.browseId), [
        'VLLM',
        'VLPLmine',
      ]);
      expect(result.continuationToken, 'playlist-page-2');
    },
  );

  test('library playlist pagination accepts shelf and append formats', () {
    for (final (renderer, field) in [
      ('gridContinuation', 'items'),
      ('musicShelfRenderer', 'contents'),
      ('musicShelfContinuation', 'contents'),
      ('appendContinuationItemsAction', 'continuationItems'),
    ]) {
      final page = parser.libraryPlaylists({
        renderer: {
          field: [twoRow('VLPLmore', 'More', 'PLAYLIST'), continuation('next')],
        },
      });
      expect(page.shelves.single.items.single.id, 'VLPLmore');
      expect(page.continuationToken, 'next');
    }
  });

  test(
    'playlist unwraps its editable header and falls back to regular shelves',
    () {
      for (final header in [
        'musicResponsiveHeaderRenderer',
        'musicDetailHeaderRenderer',
      ]) {
        final likes = parser.playlist({
          'header': {
            'musicEditablePlaylistDetailHeaderRenderer': {
              'header': {
                header: {
                  'title': txt('Liked Music'),
                  'description': txt('Favorite tracks'),
                },
              },
            },
          },
          'contents': section([
            {
              'musicPlaylistShelfRenderer': {'contents': []},
            },
            {
              'musicShelfRenderer': {
                'contents': [
                  row('liked', 'Liked track'),
                  continuation('more-likes'),
                ],
              },
            },
          ]),
        }, 'VLLM');
        expect(likes.title, 'Liked Music');
        expect(likes.description, 'Favorite tracks');
        expect(likes.tracks.single.id, 'liked');
        expect(likes.continuationToken, 'more-likes');
      }
    },
  );

  test('Home shelves, quick picks, two-row cards, responsive rows and a continuation', () {
    final result = parser.home({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': section([
                  carousel('Quick picks', [
                    row('song', 'Track'),
                    false,
                    {'musicTwoRowItemRenderer': 'bad'},
                  ]),
                  carousel('Albums', [twoRow('MPREalbum', 'Record', 'ALBUM')]),
                  continuation('home-more'),
                ]),
              },
            },
          ],
        },
      },
    });
    expect(result.shelves.map((s) => s.title), ['Quick picks', 'Albums']);
    final track = result.shelves.first.items.single.track!;
    expect(track.artists.single.id, 'UCsinger');
    expect(track.durationMs, 185000);
    expect(result.shelves.last.items.single.kind, CatalogItemKind.album);
    expect(result.continuationToken, 'home-more');
  });

  test('Explore mood sections retain stripe color and browse params', () {
    final moods = parser.moods(
      section([
        carousel('Genres', [
          {
            'musicNavigationButtonRenderer': {
              'buttonText': txt('Jazz'),
              'clickCommand': browse(
                'FEmusic_moods_and_genres_category',
                'MOOD',
                params: 'p',
              ),
              'solid': {'leftStripeColor': 0xff00aa00},
            },
          },
        ]),
      ]),
    );
    final jazz = moods.single.categories.single;
    expect(moods.single.title, 'Genres');
    expect(
      (jazz.title, jazz.params, jazz.colorArgb),
      ('Jazz', 'p', 0xff00aa00),
    );
  });

  test('Search All top result plus filtered results and exact API params', () {
    final contents = {
      'contents': section([
        {
          'musicCardShelfRenderer': {
            'header': {
              'musicCardShelfHeaderBasicRenderer': {'title': txt('Top Result')},
            },
            'title': txt('The track'),
            'navigationEndpoint': watch('best'),
            'subtitle': txt('Song'),
            'contents': [row('other', 'Other')],
          },
        },
        {
          'musicShelfRenderer': {
            'title': txt('Songs'),
            'contents': [row('other', 'Other'), continuation('more')],
          },
        },
      ]),
    };
    final all = parser.search(contents, 'test', SearchFilter.all);
    expect(all.shelves.first.title, 'Top Result');
    expect(all.shelves.first.items.first.track!.id, 'best');
    expect(all.continuationToken, 'more');
    expect(
      parser.search(contents, 'test', SearchFilter.songs).filter,
      SearchFilter.songs,
    );
    expect(InnerTubeClients.searchParams, {
      SearchFilter.all: null,
      SearchFilter.songs: 'EgWKAQIIAWoKEAkQChAFEAMQBA==',
      SearchFilter.albums: 'EgWKAQIYAWoKEAkQChAFEAMQBA==',
      SearchFilter.artists: 'EgWKAQIgAWoKEAkQChAFEAMQBA==',
      SearchFilter.playlists: 'EgWKAQIoAWoKEAkQChAFEAMQBA==',
      SearchFilter.videos: 'EgWKAQIQAWoKEAkQChAFEAMQBA==',
    });
  });

  test('suggestions include phrases and entity rows', () {
    final result = parser.suggestions({
      'contents': [
        {
          'searchSuggestionsSectionRenderer': {
            'contents': [
              {
                'searchSuggestionRenderer': {'suggestion': txt('one two')},
              },
              row('abc', 'Song'),
              twoRow('UCartist', 'Artist', 'ARTIST'),
            ],
          },
        },
      ],
    });
    expect(result.map((s) => s.text), ['one two', 'Song', 'Artist']);
    expect(result.first.item, isNull);
    expect(result.last.item?.kind, CatalogItemKind.artist);
  });

  test('artist header, tracks, radio, shuffle and discography shelves', () {
    final artist = parser.artist({
      'header': {
        'musicImmersiveHeaderRenderer': {
          'title': txt('Singer'),
          'subscriberCountText': txt('1M subscribers'),
          'startRadioButton': {
            'watchPlaylistEndpoint': {'playlistId': 'RDradio'},
          },
          'playButton': {
            'watchPlaylistEndpoint': {'playlistId': 'RDAshuffle'},
          },
        },
      },
      'contents': section([
        carousel('Songs', [row('song', 'Track')]),
        carousel('Albums', [twoRow('MPREalbum', 'Record', 'ALBUM')]),
        carousel('Related artists', [twoRow('UCrelated', 'Related', 'ARTIST')]),
      ]),
    }, 'UCsinger');
    expect(artist.artist.name, 'Singer');
    expect(artist.audience, '1M subscribers');
    expect(artist.radioPlaylistId, 'RDradio');
    expect(artist.shufflePlaylistId, 'RDAshuffle');
    expect(artist.topTracks.single.title, 'Track');
    expect(artist.shelves.last.items.single.kind, CatalogItemKind.artist);
  });

  test(
    'album tracks inherit missing credits, title, artwork, and album ID',
    () {
      final album = parser.album({
        'header': {
          'musicResponsiveHeaderRenderer': {
            'title': txt('Record'),
            'subtitle': txt('Album • 2024'),
            'straplineTextOne': {
              'runs': [
                {
                  'text': 'Singer',
                  'navigationEndpoint': browse('UCsinger', 'ARTIST'),
                },
              ],
            },
            'thumbnail': {
              'musicThumbnailRenderer': {
                'thumbnail': {
                  'thumbnails': [
                    {'url': 'https://img.test/art'},
                  ],
                },
              },
            },
          },
        },
        'contents': section([
          {
            'musicShelfRenderer': {
              'contents': [row('song', 'Track', artist: false)],
            },
          },
        ]),
      }, 'MPREalbum');
      final track = album.tracks.single;
      expect(album.year, 2024);
      expect(track.album?.id, 'MPREalbum');
      expect(track.artists.single.id, 'UCsinger');
      expect(track.artworkUrl, 'https://img.test/art');
    },
  );

  test(
    'playlist reads secondary shelf and appends, ignoring suggestions reload',
    () {
      final first = parser.playlist({
        'contents': {
          'twoColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': section([
                    {
                      'musicResponsiveHeaderRenderer': {
                        'title': txt('Playlist'),
                      },
                    },
                  ]),
                },
              },
            ],
            'secondaryContents': section([
              {
                'musicPlaylistShelfRenderer': {
                  'contents': [row('a', 'A'), continuation('next-page')],
                },
              },
              {
                'musicShelfRenderer': {
                  'title': txt('Suggestions'),
                  'contents': [row('x', 'X')],
                  'continuations': [
                    {
                      'reloadContinuationData': {'continuation': 'not-a-page'},
                    },
                  ],
                },
              },
            ]),
          },
        },
      }, 'VL1');
      expect(first.title, 'Playlist');
      expect(first.tracks.map((t) => t.id), ['a']);
      expect(first.continuationToken, 'next-page');
      final next = parser.playlist({
        'onResponseReceivedActions': [
          {
            'reloadContinuationItemsCommand': {
              'continuationItems': [row('x', 'X'), continuation('bad')],
            },
          },
          {
            'appendContinuationItemsAction': {
              'continuationItems': [row('b', 'B'), continuation('last')],
            },
          },
        ],
      }, 'VL1');
      expect(next.tracks.single.id, 'b');
      expect(next.continuationToken, 'last');
    },
  );

  test('radio chooses ATV counterpart and keeps timing from the panel', () {
    final radio = parser.radio({
      'playlistPanelRenderer': {
        'contents': [
          {
            'playlistPanelVideoRenderer': {
              'title': txt('The song'),
              'videoId': 'video',
              'navigationEndpoint': watch('video', 'OMV'),
              'lengthText': txt('4:04'),
              'longBylineText': txt('Singer'),
              'counterpart': [
                {
                  'counterpartRenderer': {
                    'navigationEndpoint': watch('dub', 'UGC'),
                  },
                },
                {
                  'counterpartRenderer': {'navigationEndpoint': watch('audio')},
                },
              ],
            },
          },
        ],
        'continuations': [
          {
            'nextRadioContinuationData': {'continuation': 'radio-next'},
          },
        ],
      },
    });
    final track = radio.shelves.single.items.single.track!;
    expect(
      (track.id, track.isVideo, track.durationMs),
      ('audio', false, 244000),
    );
    expect(radio.continuationToken, 'radio-next');
  });
}
