import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:naive_mobile/account_screen.dart';
import 'package:naive_mobile/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('com.naive/downloader');
  const events = MethodChannel('com.naive/download-events');
  const downloadEvents = EventChannel('com.naive/download-events');

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'naive.downloaderFilesReady': true,
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          if (call.method == 'hasYouTubeCookies') return false;
          return true;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(events, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(events, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(downloadEvents, null);
  });

  testWidgets('first launch prepares downloader files before showing home', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'naive.downloaderFilesReady': false,
    });

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();

    expect(find.text('Prepare Naive'), findsOneWidget);
    expect(find.text('DOWNLOAD ANYTHING.'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('prepare-downloader-button')));
    await tester.pumpAndSettle();

    expect(find.text('DOWNLOAD ANYTHING.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('prepare-downloader-button')),
      findsNothing,
    );
  });

  test('parses TikWM options and thumbnail metadata', () {
    final video = VideoDetails.fromMap({
      'type': 'video',
      'video': {
        'title': 'TikTok clip',
        'url': 'https://www.tiktok.com/@creator/video/123',
        'thumb': 'https://cdn.example/cover.jpg',
      },
      'options': [
        {
          'label': 'HD · High Quality',
          'kind': 'video',
          'container': 'mp4',
          'dl': 'opaque-hd',
          'downloadUrl': 'https://v16.tiktokcdn.com/hd.mp4',
          'ttMix': true,
        },
        {
          'label': 'Normal · Basic Audio',
          'kind': 'video',
          'container': 'mp4',
          'dl': 'opaque-normal',
        },
      ],
    });

    expect(video.thumbnail, 'https://cdn.example/cover.jpg');
    expect(video.formats, hasLength(2));
    expect(video.formats.first.downloadId, 'opaque-hd');
    expect(
      video.formats.first.downloadUrl,
      'https://v16.tiktokcdn.com/hd.mp4',
    );
    expect(video.formats.first.ttMix, isTrue);
    expect(video.formats.last.downloadId, 'opaque-normal');
  });

  testWidgets('renders the native downloader screen', (tester) async {
    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();

    expect(find.text('Naive'), findsOneWidget);
    expect(find.text('DOWNLOAD ANYTHING.'), findsOneWidget);
    expect(find.bySemanticsLabel('YouTube'), findsOneWidget);
    expect(find.bySemanticsLabel('TikTok'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('DOWNLOADS'), findsOneWidget);
    expect(find.text('WEBSITE'), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-home-icon')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-downloads-icon')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-website-icon')), findsOneWidget);
    expect(
      tester
          .widget<LottieBuilder>(find.byKey(const ValueKey('nav-home-icon')))
          .width,
      28,
    );
    final homeFill = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('nav-home-fill')),
    );
    expect((homeFill.decoration! as BoxDecoration).color, Colors.transparent);
    final homeIconFilter = tester.widget<ColorFiltered>(
      find.ancestor(
        of: find.byKey(const ValueKey('nav-home-icon')),
        matching: find.byType(ColorFiltered),
      ),
    );
    expect(
      homeIconFilter.colorFilter,
      const ColorFilter.mode(Colors.black, BlendMode.modulate),
    );
    expect(find.text('STT'), findsNothing);
    expect(find.text('Fonts'), findsNothing);
    expect(find.text('More'), findsNothing);

    final searchBox = tester.widget<Container>(
      find.byKey(const ValueKey('main-search-box')),
    );
    expect(
      (searchBox.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(99),
    );

    final heroCard = tester.widget<Container>(
      find.byKey(const ValueKey('main-hero-card')),
    );
    expect(heroCard.padding, const EdgeInsets.fromLTRB(24, 26, 24, 24));
    expect(
      (heroCard.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(16),
    );

    final pasteButton = tester.widget<Material>(
      find.byKey(const ValueKey('main-paste-button')),
    );
    expect(pasteButton.borderRadius, BorderRadius.circular(99));
  });

  testWidgets('updates yt-dlp from the header action', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          if (call.method == 'hasYouTubeCookies') return false;
          if (call.method == 'updateYtDlp') return true;
          return null;
        });

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Update yt-dlp'));
    await tester.pumpAndSettle();

    expect(calls.where((call) => call.method == 'updateYtDlp'), hasLength(1));
    expect(
      find.text(
        'yt-dlp is up to date. FFmpeg updates with Naive app releases.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('plays navigation animations only after their tabs are tapped', (
    tester,
  ) async {
    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();

    final homeAnimation =
        tester
                .widget<LottieBuilder>(
                  find.byKey(const ValueKey('nav-home-icon')),
                )
                .controller!
            as AnimationController;
    final downloadsAnimation =
        tester
                .widget<LottieBuilder>(
                  find.byKey(const ValueKey('nav-downloads-icon')),
                )
                .controller!
            as AnimationController;
    expect(homeAnimation.isAnimating, isFalse);
    expect(downloadsAnimation.isAnimating, isFalse);

    await tester.tap(find.text('HOME'));
    await tester.pump();
    expect(homeAnimation.isAnimating, isTrue);
    expect(downloadsAnimation.isAnimating, isFalse);
    await tester.pumpAndSettle();

    await tester.tap(find.text('DOWNLOADS'));
    await tester.pump();
    expect(downloadsAnimation.isAnimating, isTrue);
    expect(homeAnimation.isAnimating, isFalse);
    final downloadsFill = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('nav-downloads-fill')),
    );
    expect(
      (downloadsFill.decoration! as BoxDecoration).color,
      Colors.transparent,
    );
    final downloadsIconFilter = tester.widget<ColorFiltered>(
      find.ancestor(
        of: find.byKey(const ValueKey('nav-downloads-icon')),
        matching: find.byType(ColorFiltered),
      ),
    );
    expect(
      downloadsIconFilter.colorFilter,
      const ColorFilter.mode(Colors.black, BlendMode.modulate),
    );
  });

  testWidgets('animates source lookup until formats are returned', (
    tester,
  ) async {
    final resolveResult = Completer<String>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          if (call.method == 'resolve') return resolveResult.future;
          return true;
        });

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://youtu.be/example');
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump();

    final progressAnimation =
        tester
                .widget<AnimatedBuilder>(
                  find.byKey(const ValueKey('source-connection-animation')),
                )
                .animation
            as AnimationController;
    expect(progressAnimation.isAnimating, isTrue);
    expect(find.text('6%'), findsNothing);

    resolveResult.complete(
      jsonEncode({
        'video': {
          'title': 'Example video',
          'url': 'https://youtu.be/example',
          'author': '',
          'thumbnail': '',
          'duration': 30,
        },
        'formats': [
          {
            'label': '360p - SD',
            'kind': 'video',
            'extension': 'mp4',
            'videoFormatId': '18',
            'audioFormatId': null,
            'height': 360,
            'sizeBytes': null,
          },
        ],
      }),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(progressAnimation.isAnimating, isFalse);
    expect(find.text('Example video'), findsNWidgets(2));

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Example video'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Example video'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('opens Website in the default browser and fills the bottom bar', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          return true;
        });
    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();

    final bar = find.byKey(const ValueKey('main-bottom-bar'));
    expect(tester.getSize(bar).width, greaterThan(700));
    final barContainer = tester.widget<Container>(bar);
    expect(
      (barContainer.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(70),
    );
    expect(
      tester.getRect(bar).center.dx,
      closeTo(
        tester.view.physicalSize.width / tester.view.devicePixelRatio / 2,
        1,
      ),
    );

    await tester.tap(find.text('WEBSITE'));
    await tester.pump();

    final websiteCalls = calls
        .where((call) => call.method == 'openUrl')
        .toList();
    expect(websiteCalls, hasLength(1));
    expect(websiteCalls.single.arguments, {'url': 'https://naiveextra.site'});
  });

  testWidgets('imports and removes YouTube cookie files', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          if (call.method == 'hasYouTubeCookies') return false;
          if (call.method == 'importYouTubeCookies') return true;
          return null;
        });

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('YouTube cookies'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No cookie file is imported.'), findsOneWidget);

    await tester.tap(find.text('Import cookies.txt'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'importYouTubeCookies'),
      hasLength(1),
    );

    await tester.tap(find.byTooltip('YouTube cookies'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('A cookie file is stored privately'),
      findsOneWidget,
    );
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'removeYouTubeCookies'),
      hasLength(1),
    );
  });

  testWidgets('restores persisted download history', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          return null;
        });
    SharedPreferences.setMockInitialValues({
      'naive.downloaderFilesReady': true,
      'naive.downloads': jsonEncode([
        {
          'id': 'saved-1',
          'title': 'Saved video',
          'status': 'completed',
          'progress': 100,
          'location': 'content://downloads/saved-1',
          'error': '',
          'thumbnail': 'https://img.example/saved.png',
        },
      ]),
    });

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOADS'));
    await tester.pumpAndSettle();

    expect(find.text('Saved video'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Downloads'), findsOneWidget);
    expect(find.byKey(const ValueKey('clear-all-icon')), findsOneWidget);
    final downloadsCard = tester.widget<Container>(
      find.byKey(const ValueKey('downloads-card')),
    );
    expect(downloadsCard.padding, const EdgeInsets.fromLTRB(24, 26, 24, 24));
    expect(
      (downloadsCard.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(16),
    );
    expect(
      find.byKey(const ValueKey('download-thumbnail-saved-1')),
      findsOneWidget,
    );
    final thumbnail = tester.widget<Image>(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is NetworkImage,
      ),
    );
    expect(
      (thumbnail.image as NetworkImage).url,
      'https://img.example/saved.png',
    );
    expect(find.byKey(const ValueKey('remove-saved-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('download-play-saved-1')), findsOneWidget);

    await tester.tap(find.byTooltip('Play download'));
    await tester.pump();

    final playCalls = calls.where((call) => call.method == 'openDownload');
    expect(playCalls, hasLength(1));
    expect(playCalls.single.arguments, {
      'location': 'content://downloads/saved-1',
      'title': 'Saved video',
    });
  });

  testWidgets('keeps paused downloads resumable and out of Clear finished', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'naive.downloaderFilesReady': true,
      'naive.downloads': jsonEncode([
        {
          'id': 'paused-1',
          'title': 'Paused video',
          'status': 'paused',
          'progress': 42,
          'location': '',
          'error': '',
        },
      ]),
    });
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          return null;
        });

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOADS'));
    await tester.pumpAndSettle();

    expect(find.text('Paused video'), findsOneWidget);
    expect(find.text('Paused · 42%'), findsOneWidget);
    expect(find.byTooltip('Resume download'), findsOneWidget);
    expect(find.byKey(const ValueKey('play-paused-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('remove-paused-1')), findsOneWidget);
    expect(find.text('Clear finished'), findsNothing);

    await tester.tap(find.byTooltip('Resume download'));
    await tester.pump();

    final resumeCalls = calls
        .where((call) => call.method == 'resumeDownload')
        .toList();
    expect(resumeCalls, hasLength(1));
    expect(resumeCalls.single.arguments, {'id': 'paused-1'});
  });

  testWidgets('shows download progress through download, merge, and save', (
    tester,
  ) async {
    MockStreamHandlerEventSink? eventSink;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          downloadEvents,
          MockStreamHandler.inline(
            onListen: (_, sink) {
              eventSink = sink;
            },
          ),
        );

    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOADS'));
    await tester.pumpAndSettle();

    eventSink!.success({
      'id': 'progress-1',
      'title': 'Progress video',
      'status': 'downloading',
      'progress': 20.0,
    });
    await tester.idle();
    await tester.pump();
    expect(find.text('Downloading · 20%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.2,
    );

    eventSink!.success({
      'id': 'progress-1',
      'title': 'Progress video',
      'status': 'merging',
      'progress': 90.0,
    });
    await tester.idle();
    await tester.pump();
    expect(find.text('Merging audio and video...'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );

    eventSink!.success({
      'id': 'progress-1',
      'title': 'Progress video',
      'status': 'saving',
      'progress': 98.0,
    });
    await tester.idle();
    await tester.pump();
    expect(find.text('Saving to Downloads · 98%'), findsOneWidget);
    expect(find.text('Clear finished'), findsNothing);
  });

  testWidgets('opens native Premium and upgrade request screens', (
    tester,
  ) async {
    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Premium'));
    await tester.pumpAndSettle();
    expect(find.text('Choose Your Experience'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('Audio up to 320 kbps'), findsOneWidget);
    expect(find.text('Transcriptions per day'), findsNothing);
    expect(find.text('Premium backgrounds and animations'), findsNothing);
    expect(find.text('All premium images and emojis'), findsNothing);
    expect(
      find.text(
        'Premium is not available for purchase yet. Send an upgrade request '
        'and Naive will contact you on WhatsApp.',
      ),
      findsNothing,
    );

    await tester.drag(find.byType(ListView).last, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Request Upgrade'));
    await tester.tap(find.text('Request Upgrade'));
    await tester.pumpAndSettle();
    expect(
      find.text('Leave your details and we will contact you on WhatsApp.'),
      findsOneWidget,
    );
    expect(find.text('WhatsApp number'), findsOneWidget);

    await tester.ensureVisible(find.text('Send Request'));
    await tester.tap(find.text('Send Request'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter your name.'), findsOneWidget);
  });

  testWidgets('shows native account form when no server is configured', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: AccountScreen(serverUrl: '')),
    );
    await tester.pumpAndSettle();

    expect(find.text('Log in or sign up'), findsOneWidget);
    expect(
      find.text(
        'No valid HTTPS server address is configured. Set NAIVE_API_URL to your server URL.',
      ),
      findsOneWidget,
    );
    expect(find.text('Email address'), findsOneWidget);
  });

  testWidgets('opens the Downloads tab with an empty state', (tester) async {
    await tester.pumpWidget(const NaiveApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOADS'));
    await tester.pumpAndSettle();

    expect(find.text('Your downloads will appear here.'), findsOneWidget);
  });
}
