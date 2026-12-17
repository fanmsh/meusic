import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meusic/core/utils/result.dart';
import 'package:meusic/data/innertube/innertube_client.dart';
import 'package:meusic/data/innertube/json_read.dart';
import 'package:meusic/data/innertube/ytmusic_repository.dart';
import 'package:meusic/data/models/catalog_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('coalesces visitor bootstrap, captures live token and sends exact catalog context', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    var bootstrapCalls = 0;
    final requests = <RequestOptions>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (req, handler) {
          if (req.uri.path == '/sw.js_data') {
            bootstrapCalls++;
            handler.resolve(
              Response<String>(
                requestOptions: req,
                statusCode: 200,
                data:
                    ")]}'\n"
                    '[[null,"CgtAAAAAAAAAAAA%3D"]]',
              ),
            );
            return;
          }
          requests.add(req);
          handler.resolve(
            Response<Object?>(
              requestOptions: req,
              statusCode: 200,
              data: {
                'responseContext': {'visitorData': 'live-token'},
                'contents': [],
              },
            ),
          );
        },
      ),
    );
    final client = InnerTubeClient(dio, prefs, hl: 'ms', gl: 'MY');
    await Future.wait([
      client.browse('FEmusic_home'),
      client.suggestions('fixture'),
    ]);
    expect(bootstrapCalls, 1);
    final browseReq = requests.where((r) => r.uri.path.endsWith('/browse')).single;
    final suggestReq =
        requests.where((r) => r.uri.path.endsWith('/get_search_suggestions')).single;
    expect(browseReq.headers['X-Goog-Visitor-Id'], 'CgtAAAAAAAAAAAA%3D');
    expect(suggestReq.headers.containsKey('X-Goog-Visitor-Id'), isFalse);
    expect(suggestReq.headers.containsKey('Cookie'), isFalse);
    expect(prefs.getString('innertube.visitorData'), 'live-token');
    await client.search(
      'fixture',
      filter: SearchFilter.albums,
      continuation: 'page-two',
    );
    final search = requests.last;
    expect(search.uri.host, 'music.youtube.com');
    expect(search.uri.path, '/youtubei/v1/search');
    expect(search.uri.queryParameters, {
      'prettyPrint': 'false',
      'hl': 'ms',
      'continuation': 'page-two',
      'ctoken': 'page-two',
    });
    expect(search.headers['X-Goog-Visitor-Id'], 'live-token');
    expect(object(search.data)['params'], 'EgWKAQIYAWoKEAkQChAFEAMQBA==');
    final context = object(field(search.data, 'client'));
    expect(context['clientName'], 'WEB_REMIX');
    expect(context['gl'], 'MY');
  });

  test('catalog cache refreshes recency, evicts at 60 pages, and expires after five minutes', () async {
    SharedPreferences.setMockInitialValues({
      'innertube.visitorData': 'fixture-token',
    });
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    var calls = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          calls++;
          handler.resolve(
            Response<Object?>(
              requestOptions: request,
              statusCode: 200,
              data: {'contents': []},
            ),
          );
        },
      ),
    );
    var now = DateTime.utc(2026);
    final repo = YtMusicRepository(
      InnerTubeClient(dio, await SharedPreferences.getInstance()),
      now: () => now,
    );
    for (var i = 0; i < 60; i++) {
      expect(await repo.browse('page$i'), isA<Success<BrowsePage>>());
    }
    await repo.browse('page0');
    expect(calls, 60);
    await repo.browse('new');
    await repo.browse('page0');
    expect(calls, 61);
    await repo.browse('page1');
    expect(calls, 62);
    now = now.add(const Duration(minutes: 5));
    await repo.browse('page0');
    expect(calls, 63);
  });
}
