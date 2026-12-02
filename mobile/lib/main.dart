import 'dart:async';
import 'dart:convert';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'premium_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const NaiveApp());
}

abstract final class Palette {
  static const ink = Color(0xff111827);
  static const muted = Color(0x9effffff);
  static const glass = Color(0x8cffffff);
  static const blue = Color(0xff087ff5);
  static const green = Color(0xff35c96d);
  static const line = Color(0x33000000);
  static const panel = Color(0xfff2f2f4);
}

class NaiveApp extends StatelessWidget {
  const NaiveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Naive',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Crimson Pro',
        scaffoldBackgroundColor: const Color(0xff10121f),
        colorScheme: ColorScheme.fromSeed(
          seedColor: Palette.blue,
          brightness: Brightness.light,
        ),
      ),
      home: const DownloaderScreen(),
    );
  }
}

class VideoDetails {
  const VideoDetails({
    required this.title,
    required this.url,
    this.author = '',
    this.thumbnail = '',
    this.duration,
    this.formats = const [],
  });

  final String title;
  final String url;
  final String author;
  final String thumbnail;
  final int? duration;
  final List<VideoFormat> formats;

  factory VideoDetails.fromMap(Map<Object?, Object?> json) {
    final video = json['video'] as Map<Object?, Object?>? ?? json;
    final options =
        (json['formats'] as List<Object?>? ??
                json['options'] as List<Object?>? ??
                const <Object?>[])
            .whereType<Map<Object?, Object?>>()
            .map(VideoFormat.fromMap)
            .toList();
    return VideoDetails(
      title: '${video['title'] ?? 'Video'}',
      url: '${video['url'] ?? ''}',
      author: '${video['author'] ?? ''}',
      thumbnail: '${video['thumbnail'] ?? video['thumb'] ?? ''}',
      duration: (video['duration'] as num?)?.round(),
      formats: options,
    );
  }
}

class VideoFormat {
  const VideoFormat({
    required this.label,
    required this.kind,
    required this.extension,
    required this.videoFormatId,
    this.audioFormatId,
    this.height,
    this.sizeBytes,
    this.downloadUrl = '',
    this.downloadId = '',
    this.ttFull = false,
    this.ttMix = false,
    this.fallbackDownloadId = '',
    this.kbps,
  });

  final String label;
  final String kind;
  final String extension;
  final String videoFormatId;
  final String? audioFormatId;
  final int? height;
  final int? sizeBytes;
  final String downloadUrl;
  final String downloadId;
  final bool ttFull;
  final bool ttMix;
  final String fallbackDownloadId;
  final int? kbps;

  factory VideoFormat.fromMap(Map<Object?, Object?> json) => VideoFormat(
    label: '${json['label'] ?? 'Original'}',
    kind: '${json['kind'] ?? 'video'}',
    extension: '${json['extension'] ?? json['container'] ?? 'mp4'}',
    videoFormatId: '${json['videoFormatId'] ?? ''}',
    audioFormatId: json['audioFormatId']?.toString(),
    height: (json['height'] as num?)?.round(),
    sizeBytes: (json['sizeBytes'] as num? ?? json['size'] as num?)?.round(),
    downloadUrl: '${json['downloadUrl'] ?? ''}',
    downloadId: '${json['dl'] ?? ''}',
    ttFull: json['ttFull'] == true,
    ttMix: json['ttMix'] == true,
    fallbackDownloadId: '${json['fbDl'] ?? ''}',
    kbps: (json['kbps'] as num?)?.round(),
  );
}

class DownloadEntry {
  const DownloadEntry({
    required this.id,
    required this.title,
    required this.status,
    this.progress = 0,
    this.location = '',
    this.error = '',
    this.thumbnail = '',
  });

  final String id;
  final String title;
  final String status;
  final double progress;
  final String location;
  final String error;
  final String thumbnail;

  DownloadEntry update(Map<Object?, Object?> event) => DownloadEntry(
    id: '${event['id'] ?? id}',
    title: '${event['title'] ?? title}',
    status: '${event['status'] ?? status}',
    progress: ((event['progress'] as num?)?.toDouble() ?? progress).clamp(
      0,
      100,
    ),
    location: '${event['location'] ?? location}',
    error: '${event['error'] ?? error}',
    thumbnail: '${event['thumbnail'] ?? thumbnail}',
  );

  Map<String, Object> toMap() => {
    'id': id,
    'title': title,
    'status': status,
    'progress': progress,
    'location': location,
    'error': error,
    'thumbnail': thumbnail,
  };

  factory DownloadEntry.fromMap(Map<Object?, Object?> map) => DownloadEntry(
    id: '${map['id'] ?? ''}',
    title: '${map['title'] ?? 'Video'}',
    status: '${map['status'] ?? 'error'}',
    progress: ((map['progress'] as num?)?.toDouble() ?? 0).clamp(0, 100),
    location: '${map['location'] ?? ''}',
    error: '${map['error'] ?? ''}',
    thumbnail: '${map['thumbnail'] ?? ''}',
  );
}

class DownloaderScreen extends StatefulWidget {
  const DownloaderScreen({super.key});

  @override
  State<DownloaderScreen> createState() => _DownloaderScreenState();
}

class _DownloaderScreenState extends State<DownloaderScreen>
    with TickerProviderStateMixin {
  static const _methods = MethodChannel('com.naive/downloader');
  static const _events = EventChannel('com.naive/download-events');
  static const _builtInApiEndpoint = String.fromEnvironment(
    'NAIVE_API_URL',
    defaultValue: 'https://naive-android.vercel.app',
  );

  final _queryController = TextEditingController();
  late final AnimationController _homeIconController;
  late final AnimationController _downloadsIconController;
  late final AnimationController _lookupAnimationController;
  StreamSubscription<Object?>? _subscription;
  Timer? _searchTimer;
  VideoDetails? _video;
  String? _error;
  String _stage = 'Connecting to source';
  bool _lookingUp = false;
  int _queryGeneration = 0;
  String _lastScheduledQuery = '';
  int _tabIndex = 0;
  bool _hasYouTubeCookies = false;
  bool _setupStatusLoaded = false;
  bool _downloaderFilesReady = false;
  bool _preparingDownloaderFiles = false;
  bool _updatingYtDlp = false;
  String? _setupError;
  final List<DownloadEntry> _downloads = [];
  Future<void> _historyWrite = Future<void>.value();
  String _apiBaseUrl = _builtInApiEndpoint;

  @override
  void initState() {
    super.initState();
    _homeIconController = AnimationController(vsync: this)..value = 1;
    _downloadsIconController = AnimationController(vsync: this)..value = 1;
    _lookupAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    );
    _queryController.addListener(_onQueryChanged);
    unawaited(_restoreDownloads());
    unawaited(_restoreDownloaderSetup());
    unawaited(_refreshYouTubeCookieStatus());
    _subscription = _events.receiveBroadcastStream().listen(
      _onDownloadEvent,
      onError: (Object error) {
        if (mounted) setState(() => _error = error.toString());
      },
    );
  }

  @override
  void dispose() {
    _queryController.removeListener(_onQueryChanged);
    _subscription?.cancel();
    _searchTimer?.cancel();
    _queryController.dispose();
    _homeIconController.dispose();
    _downloadsIconController.dispose();
    _lookupAnimationController.dispose();
    super.dispose();
  }

  Future<void> _restoreDownloaderSetup() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final ready = preferences.getBool('naive.downloaderFilesReady') ?? false;
      if (mounted) {
        setState(() {
          _downloaderFilesReady = ready;
          _setupStatusLoaded = true;
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _setupError = 'Could not check downloader setup: $error';
        _setupStatusLoaded = true;
      });
    }
  }

  Future<void> _prepareDownloaderFiles() async {
    if (_preparingDownloaderFiles) return;
    setState(() {
      _preparingDownloaderFiles = true;
      _setupError = null;
    });
    try {
      final ready =
          await _methods.invokeMethod<bool>('prepareDownloaderFiles') ?? false;
      if (!ready) {
        throw StateError('The downloader files were not prepared.');
      }
      final preferences = await SharedPreferences.getInstance();
      if (!await preferences.setBool('naive.downloaderFilesReady', true)) {
        throw StateError('Could not save downloader setup status.');
      }
      if (!mounted) return;
      setState(() => _downloaderFilesReady = true);
      _showMessage('yt-dlp and FFmpeg are ready on this device.');
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _setupError =
              error.message ?? 'Could not prepare yt-dlp and FFmpeg.',
        );
      }
    } on Object catch (error) {
      if (mounted) setState(() => _setupError = error.toString());
    } finally {
      if (mounted) setState(() => _preparingDownloaderFiles = false);
    }
  }

  Future<void> _updateYtDlp() async {
    if (_updatingYtDlp) return;
    if (_downloads.any((entry) => _isDownloadActive(entry.status))) {
      _showMessage(
        'Wait for active downloads to finish before updating yt-dlp.',
      );
      return;
    }
    setState(() => _updatingYtDlp = true);
    try {
      final updated = await _methods.invokeMethod<bool>('updateYtDlp') ?? false;
      if (!updated) throw StateError('yt-dlp was not updated.');
      if (mounted) {
        _showMessage(
          'yt-dlp is up to date. FFmpeg updates with Naive app releases.',
        );
      }
    } on PlatformException catch (error) {
      if (mounted) {
        _showMessage(error.message ?? 'Could not update yt-dlp.');
      }
    } on Object catch (error) {
      if (mounted) _showMessage(error.toString());
    } finally {
      if (mounted) setState(() => _updatingYtDlp = false);
    }
  }

  Future<bool> _prepareDownloads() async {
    try {
      return await _methods.invokeMethod<bool>('prepareDownloads') ?? false;
    } on PlatformException catch (error) {
      if (mounted) {
        _showMessage(
          error.message ?? 'Could not request download permissions.',
        );
      }
      return false;
    }
  }

  Future<void> _refreshYouTubeCookieStatus() async {
    try {
      final hasCookies =
          await _methods.invokeMethod<bool>('hasYouTubeCookies') ?? false;
      if (mounted) setState(() => _hasYouTubeCookies = hasCookies);
    } on PlatformException catch (error) {
      if (mounted) {
        _showMessage(error.message ?? 'Could not check YouTube cookie status.');
      }
    }
  }

  Future<void> _importYouTubeCookies() async {
    try {
      final imported =
          await _methods.invokeMethod<bool>('importYouTubeCookies') ?? false;
      if (!imported || !mounted) return;
      setState(() => _hasYouTubeCookies = true);
      _showMessage('YouTube cookies imported on this device.');
    } on PlatformException catch (error) {
      if (mounted) {
        _showMessage(error.message ?? 'Could not import YouTube cookies.');
      }
    }
  }

  Future<void> _removeYouTubeCookies() async {
    try {
      await _methods.invokeMethod<void>('removeYouTubeCookies');
      if (!mounted) return;
      setState(() => _hasYouTubeCookies = false);
      _showMessage('YouTube cookies removed from this device.');
    } on PlatformException catch (error) {
      if (mounted) {
        _showMessage(error.message ?? 'Could not remove YouTube cookies.');
      }
    }
  }

  Future<void> _showYouTubeCookieOptions() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('YouTube sign-in cookies'),
        content: Text(
          '${_hasYouTubeCookies ? 'A cookie file is stored privately on this device.' : 'No cookie file is imported.'} '
          'Import a Netscape-format cookies.txt exported from a browser signed in to YouTube. '
          'Naive stores it in app-private storage and attaches it only to YouTube links. '
          'Cookies are sensitive and may expire.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          if (_hasYouTubeCookies)
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                unawaited(_removeYouTubeCookies());
              },
              child: const Text('Remove'),
            ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(_importYouTubeCookies());
            },
            child: const Text('Import cookies.txt'),
          ),
        ],
      ),
    );
  }

  void _onDownloadEvent(Object? raw) {
    if (raw is! Map) return;
    final event = Map<Object?, Object?>.from(raw);
    final id = '${event['id'] ?? ''}';
    if (id.isEmpty) return;
    if (event['status'] == 'canceled') {
      final previousLength = _downloads.length;
      _downloads.removeWhere((entry) => entry.id == id);
      if (_downloads.length != previousLength) {
        setState(() {});
        unawaited(_persistDownloads());
      }
      return;
    }
    final index = _downloads.indexWhere((entry) => entry.id == id);
    final previous = index < 0 ? null : _downloads[index];
    final entry = DownloadEntry(
      id: id,
      title: '${event['title'] ?? 'Video'}',
      status: '${event['status'] ?? 'Queued'}',
    ).update(event);
    setState(() {
      if (index >= 0) {
        _downloads[index] = entry;
      } else {
        _downloads.insert(0, entry);
      }
    });
    if (previous == null ||
        previous.status != entry.status ||
        previous.location != entry.location ||
        previous.error != entry.error) {
      unawaited(_persistDownloads());
    }
  }

  Future<void> _restoreDownloads() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final encoded = preferences.getString('naive.downloads');
      final endpoint = _builtInApiEndpoint;
      if (endpoint.isNotEmpty && mounted) {
        setState(() => _apiBaseUrl = endpoint);
      }
      if (encoded == null) return;
      final restored = (jsonDecode(encoded) as List<Object?>)
          .whereType<Map<Object?, Object?>>()
          .map(DownloadEntry.fromMap)
          .where((entry) => entry.id.isNotEmpty)
          .map((entry) {
            if (_isDownloadActive(entry.status)) {
              return DownloadEntry(
                id: entry.id,
                title: entry.title,
                status: 'error',
                progress: entry.progress,
                location: entry.location,
                error: 'Download interrupted when the app stopped.',
                thumbnail: entry.thumbnail,
              );
            }
            return entry;
          })
          .take(50)
          .toList();
      if (!mounted) return;
      setState(() {
        for (final entry in restored.reversed) {
          if (!_downloads.any((current) => current.id == entry.id)) {
            _downloads.add(entry);
          }
        }
      });
      unawaited(_persistDownloads());
    } on Object catch (error) {
      if (mounted) _showMessage('Could not restore download history: $error');
    }
  }

  Future<void> _persistDownloads() {
    final snapshot = jsonEncode(
      _downloads.take(50).map((entry) => entry.toMap()).toList(),
    );
    _historyWrite = _historyWrite
        .then((_) async {
          final preferences = await SharedPreferences.getInstance();
          await preferences.setString('naive.downloads', snapshot);
        })
        .catchError((Object error) {
          if (mounted) _showMessage('Could not save download history: $error');
        });
    return _historyWrite;
  }

  bool _isDownloadActive(String status) => const {
    'queued',
    'preparing',
    'downloading',
    'merging',
    'saving',
  }.contains(status);

  Future<void> _removeDownload(DownloadEntry entry) async {
    try {
      if (entry.status == 'queued' ||
          entry.status == 'downloading' ||
          entry.status == 'paused') {
        await _methods.invokeMethod<void>('cancelDownload', {'id': entry.id});
      }
      if (!mounted) return;
      setState(() => _downloads.removeWhere((item) => item.id == entry.id));
      await _persistDownloads();
    } on PlatformException catch (error) {
      if (mounted) _showMessage(error.message ?? 'Could not remove download.');
    }
  }

  Future<void> _toggleDownloadPause(DownloadEntry entry) async {
    final method = entry.status == 'paused'
        ? 'resumeDownload'
        : 'pauseDownload';
    try {
      await _methods.invokeMethod<void>(method, {'id': entry.id});
    } on PlatformException catch (error) {
      if (mounted) _showMessage(error.message ?? 'Could not update download.');
    }
  }

  void _openPremium() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PremiumScreen(serverUrl: _apiBaseUrl),
      ),
    );
  }

  Future<void> _clearFinishedDownloads() async {
    final removable = _downloads
        .where(
          (entry) =>
              entry.status != 'queued' &&
              entry.status != 'downloading' &&
              entry.status != 'paused',
        )
        .toList();
    if (removable.isEmpty) return;
    setState(() => _downloads.removeWhere(removable.contains));
    await _persistDownloads();
  }

  Future<void> _paste() async {
    final value = await Clipboard.getData(Clipboard.kTextPlain);
    final text = value?.text;
    if (text == null || text.isEmpty) return;
    _queryController.text = text.trim();
    _planSearch(_queryController.text, immediate: true);
  }

  void _onQueryChanged() {
    if (mounted) setState(() {});
  }

  void _clearSearch() {
    _queryController.clear();
    _planSearch('');
  }

  void _planSearch(String value, {bool immediate = false}) {
    final query = value.trim();
    _searchTimer?.cancel();
    if (query.isEmpty) {
      _queryGeneration++;
      _lastScheduledQuery = '';
      setState(() {
        _lookingUp = false;
        _video = null;
        _error = null;
      });
      _lookupAnimationController
        ..stop()
        ..value = 0;
      return;
    }
    if (query == _lastScheduledQuery) return;
    _lastScheduledQuery = query;
    final generation = ++_queryGeneration;
    final link = RegExp(
      r'^(https?://|www\.|[\w.-]+\.[a-z]{2,}/)',
      caseSensitive: false,
    ).hasMatch(query);
    if (!link && query.length < 3) return;
    _searchTimer = Timer(
      Duration(
        milliseconds: immediate
            ? 0
            : link
            ? 300
            : 700,
      ),
      () => _lookup(rawQuery: query, generation: generation),
    );
  }

  Future<void> _lookup({String? rawQuery, int? generation}) async {
    final query = (rawQuery ?? _queryController.text).trim();
    if (query.isEmpty) {
      setState(() => _error = 'Paste a link or type a search.');
      return;
    }
    _searchTimer?.cancel();
    if (generation == null) {
      _lastScheduledQuery = query;
      generation = ++_queryGeneration;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _lookingUp = true;
      _error = null;
      _video = null;
      _stage = 'Connecting to source';
    });
    _lookupAnimationController.repeat();
    try {
      final response = await _methods.invokeMethod<String>('resolve', {
        'query': query,
        'apiBaseUrl': _builtInApiEndpoint,
      });
      if (response == null) throw StateError('The extractor returned no data.');
      final decoded = Map<Object?, Object?>.from(jsonDecode(response) as Map);
      final parsed = VideoDetails.fromMap(decoded);
      if (parsed.formats.isEmpty) {
        throw StateError('No downloadable formats were found for this video.');
      }
      if (!mounted || generation != _queryGeneration) return;
      setState(() {
        _video = parsed;
        _lookingUp = false;
      });
      _lookupAnimationController
        ..stop()
        ..value = 0;
      await _showFormatPicker(parsed);
    } on PlatformException catch (error) {
      if (!mounted || generation != _queryGeneration) return;
      setState(() {
        _lookingUp = false;
        _error = error.message ?? 'Could not read this video.';
      });
      _lookupAnimationController
        ..stop()
        ..value = 0;
    } on Object catch (error) {
      if (!mounted || generation != _queryGeneration) return;
      setState(() {
        _lookingUp = false;
        _error = error.toString().replaceFirst('Bad state: ', '');
      });
      _lookupAnimationController
        ..stop()
        ..value = 0;
    }
  }

  Future<void> _showFormatPicker(VideoDetails video) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => FormatPicker(
        video: video,
        onDownload: (format) {
          Navigator.of(context).pop();
          _startDownload(video, format);
        },
      ),
    );
  }

  Future<void> _startDownload(VideoDetails video, VideoFormat format) async {
    try {
      if (!await _prepareDownloads()) {
        if (mounted) {
          setState(
            () => _error = 'Storage permission is required to download.',
          );
        }
        return;
      }
      await _methods.invokeMethod<void>('startDownload', {
        'url': video.url,
        'title': video.title,
        'thumbnail': video.thumbnail,
        'apiBaseUrl': _builtInApiEndpoint,
        'format': jsonEncode({
          'label': format.label,
          'kind': format.kind,
          'extension': format.extension,
          'videoFormatId': format.videoFormatId,
          'audioFormatId': format.audioFormatId,
          'downloadUrl': format.downloadUrl,
          'duration': video.duration,
          'dl': format.downloadId,
          'ttFull': format.ttFull,
          'ttMix': format.ttMix,
          'fbDl': format.fallbackDownloadId,
          'kbps': format.kbps,
        }),
      });
      if (mounted) setState(() => _tabIndex = 1);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message ?? 'Could not start the download.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/images/bg.webp', fit: BoxFit.cover),
          ColoredBox(color: Colors.white.withValues(alpha: 0.22)),
          SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: !_setupStatusLoaded
                    ? const Center(
                        child: CircularProgressIndicator(color: Palette.ink),
                      )
                    : !_downloaderFilesReady
                    ? _buildDownloaderSetup()
                    : _tabIndex == 0
                    ? _buildDiscover()
                    : _buildDownloadsScreen(),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _downloaderFilesReady ? _buildBottomBar() : null,
    );
  }

  Widget _buildDownloaderSetup() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: _glassCard(
          key: const ValueKey('downloader-setup-card'),
          borderRadius: 18,
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Image.asset(
                  'assets/images/logo.webp',
                  width: 58,
                  height: 58,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Prepare Naive',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Palette.ink,
                  fontFamily: 'Bricolage Grotesque',
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Set up yt-dlp and FFmpeg on this device to download and merge videos. The required files are included with the app and are prepared in private app storage.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Palette.ink,
                  fontSize: 15,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'yt-dlp can be updated here at any time. FFmpeg is bundled with Naive and updates when you install a newer app version.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xff424242),
                  fontSize: 13,
                  height: 1.3,
                ),
              ),
              if (_setupError != null) ...[
                const SizedBox(height: 14),
                Text(
                  _setupError!,
                  key: const ValueKey('downloader-setup-error'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xffb42318),
                    fontSize: 13,
                  ),
                ),
              ],
              const SizedBox(height: 22),
              SizedBox(
                height: 50,
                child: FilledButton.icon(
                  key: const ValueKey('prepare-downloader-button'),
                  onPressed: _preparingDownloaderFiles
                      ? null
                      : _prepareDownloaderFiles,
                  icon: _preparingDownloaderFiles
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded),
                  label: Text(
                    _preparingDownloaderFiles
                        ? 'Preparing files...'
                        : 'Prepare required files',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiscover() {
    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12.5, 10, 12.5, 112),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              _buildHeader(),
              const SizedBox(height: 9),
              _buildHero(),
              const SizedBox(height: 12),
              if (_video != null) _buildResolvedCard(_video!),
              if (_lookingUp) _buildLookupProgress(),
              if (_error != null) _buildError(),
              const SizedBox(height: 12),
              Center(
                child: Opacity(
                  opacity: 0.62,
                  child: Image.asset(
                    'assets/images/tree.webp',
                    width: 300,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return SizedBox(
      height: 40.5,
      child: Row(
        children: [
          Image.asset(
            'assets/images/logo.webp',
            width: 33.5,
            height: 33.5,
            fit: BoxFit.contain,
          ),
          const SizedBox(width: 9),
          const Text(
            'Naive',
            style: TextStyle(
              color: Colors.black,
              fontFamily: 'Bricolage Grotesque',
              fontSize: 24,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              height: 1,
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'YouTube cookies',
            onPressed: _showYouTubeCookieOptions,
            icon: const Icon(Icons.cookie_outlined, color: Color(0xff111827)),
          ),
          IconButton(
            tooltip: 'Update yt-dlp',
            onPressed: _updatingYtDlp ? null : _updateYtDlp,
            icon: _updatingYtDlp
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.system_update_alt, color: Color(0xff111827)),
          ),
          IconButton(
            tooltip: 'Premium',
            onPressed: _openPremium,
            icon: const Icon(Icons.diamond_outlined, color: Color(0xff111827)),
          ),
        ],
      ),
    );
  }

  Widget _buildHero() {
    return _glassCard(
      key: const ValueKey('main-hero-card'),
      borderRadius: 16,
      padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'DOWNLOAD ANYTHING.',
            style: TextStyle(
              color: Color(0xff040404),
              fontFamily: 'Bricolage Grotesque',
              fontSize: 25,
              fontWeight: FontWeight.w400,
              letterSpacing: 2,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 5.5),
          const Text(
            'PASTE A VIDEO LINK AND CHOOSE YOUR QUALITY.',
            style: TextStyle(
              color: Color(0xff040404),
              fontFamily: 'Bricolage Grotesque',
              fontSize: 10,
              fontWeight: FontWeight.w300,
              letterSpacing: 0.9,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 10.5),
          SizedBox(
            height: 29,
            child: Row(
              children: const [
                _SourceLogo(
                  asset: 'assets/images/icons8-youtube-logo-94.png',
                  name: 'YouTube',
                ),
                SizedBox(width: 14),
                _SourceLogo(
                  asset: 'assets/images/icons8-tiktok-logo-94.png',
                  name: 'TikTok',
                ),
                SizedBox(width: 14),
                _SourceLogo(
                  asset: 'assets/images/icons8-facebook-logo-94.png',
                  name: 'Facebook',
                ),
                SizedBox(width: 14),
                _SourceLogo(
                  asset: 'assets/images/icons8-instagram-logo-94.png',
                  name: 'Instagram',
                ),
              ],
            ),
          ),
          const SizedBox(height: 10.5),
          _buildSearch(),
          if (_error != null) ...[
            const SizedBox(height: 7),
            Text(
              _error!,
              style: const TextStyle(
                color: Color(0xffb42318),
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Container(
      key: const ValueKey('main-search-box'),
      height: 54,
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: BoxDecoration(
        color: const Color(0x8c505054),
        border: Border.all(color: const Color(0xc24f4f4f)),
        borderRadius: BorderRadius.circular(99),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2bffffff),
            offset: Offset(0, 1),
            blurRadius: 0,
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(Icons.search, size: 20, color: Color(0xffdbdbdb)),
          const SizedBox(width: 5.5),
          Expanded(
            child: TextField(
              controller: _queryController,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.search,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'Roboto',
                fontSize: 13,
              ),
              decoration: const InputDecoration(
                hintText: 'Paste a video or reel link…',
                hintStyle: TextStyle(color: Color(0xa8ffffff), fontSize: 13),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: _planSearch,
              onSubmitted: (_) => _lookup(),
            ),
          ),
          const SizedBox(width: 5),
          _smallAction(
            icon: _queryController.text.trim().isEmpty
                ? Icons.content_paste_rounded
                : Icons.close,
            background: const Color(0xdcffffff),
            foreground: const Color(0xff1f2937),
            tooltip: _queryController.text.trim().isEmpty ? 'Paste' : 'Clear',
            onPressed: _queryController.text.trim().isEmpty
                ? _paste
                : _clearSearch,
          ),
        ],
      ),
    );
  }

  Widget _smallAction({
    required IconData icon,
    required Color background,
    required Color foreground,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: 35,
      height: 35,
      child: Material(
        key: const ValueKey('main-paste-button'),
        color: background,
        borderRadius: BorderRadius.circular(99),
        child: IconButton(
          padding: EdgeInsets.zero,
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, size: 19, color: foreground),
        ),
      ),
    );
  }

  Widget _buildLookupProgress() {
    return _panel(
      margin: const EdgeInsets.only(top: 9),
      child: Row(
        children: [
          AnimatedBuilder(
            key: const ValueKey('source-connection-animation'),
            animation: _lookupAnimationController,
            builder: (context, child) {
              return SizedBox(
                width: 48,
                height: 48,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    ...List.generate(2, (index) {
                      final phase =
                          (_lookupAnimationController.value + index * 0.5) % 1;
                      final diameter = 22 + phase * 25;
                      return Container(
                        width: diameter,
                        height: diameter,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xff1d6fe8)
                                .withValues(alpha: (1 - phase) * 0.55),
                            width: 1.7,
                          ),
                        ),
                      );
                    }),
                    Container(
                      width: 27,
                      height: 27,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [Color(0xff56b4ff), Color(0xff1d6fe8)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: const Icon(
                        Icons.travel_explore_rounded,
                        color: Colors.white,
                        size: 17,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _stage,
              style: const TextStyle(
                color: Color(0xff111111),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(onPressed: _cancelLookup, child: const Text('Cancel')),
        ],
      ),
    );
  }

  void _cancelLookup() {
    _searchTimer?.cancel();
    _queryGeneration++;
    setState(() => _lookingUp = false);
    _lookupAnimationController
      ..stop()
      ..value = 0;
  }

  Widget _buildResolvedCard(VideoDetails video) {
    return _panel(
      margin: const EdgeInsets.only(top: 9),
      child: Row(
        children: [
          _thumbnail(video.thumbnail, width: 82, height: 56),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xff111111),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    video.author,
                    _duration(video.duration),
                  ].where((part) => part.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xff4b5563),
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Choose quality',
            onPressed: () => _showFormatPicker(video),
            icon: const Icon(Icons.download_rounded, color: Palette.blue),
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadsScreen() {
    final hasFinished = _downloads.any(
      (item) => !_isDownloadActive(item.status) && item.status != 'paused',
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(12.5, 10, 12.5, 112),
      children: [
        _buildHeader(),
        const SizedBox(height: 9),
        _glassCard(
          key: const ValueKey('downloads-card'),
          borderRadius: 16,
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Downloads',
                      style: TextStyle(
                        color: Color(0xff111111),
                        fontFamily: 'Bricolage Grotesque',
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (hasFinished)
                    TextButton(
                      onPressed: _clearFinishedDownloads,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Clear finished'),
                          const SizedBox(width: 5),
                          SvgPicture.asset(
                            'assets/icons/clear_all.svg',
                            key: const ValueKey('clear-all-icon'),
                            width: 18,
                            height: 18,
                            colorFilter: const ColorFilter.mode(
                              Color(0xff4b5563),
                              BlendMode.srcIn,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              if (_downloads.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Column(
                    children: [
                      Icon(
                        Icons.download_for_offline_outlined,
                        size: 38,
                        color: Color(0xff4b5563),
                      ),
                      SizedBox(height: 10),
                      Text(
                        'Your downloads will appear here.',
                        style: TextStyle(
                          color: Color(0xff4b5563),
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                )
              else
                for (final item in _downloads)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: _downloadTile(item),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _downloadTile(DownloadEntry item) {
    final done = item.status == 'completed';
    final failed = item.status == 'error';
    final active = _isDownloadActive(item.status);
    final paused = item.status == 'paused';
    final statusLabel = switch (item.status) {
      'completed' => 'Saved',
      'error' => 'Failed',
      'queued' => 'Queued',
      'preparing' => 'Preparing download...',
      'downloading' when item.progress <= 0 => 'Starting download...',
      'downloading' when item.progress >= 89 => 'Finishing download...',
      'downloading' => 'Downloading · ${item.progress.round()}%',
      'merging' => 'Merging audio and video...',
      'saving' => 'Saving to Downloads · ${item.progress.round()}%',
      'paused' => 'Paused · ${item.progress.round()}%',
      _ => item.status,
    };
    final indeterminateProgress =
        item.status == 'queued' ||
        item.status == 'preparing' ||
        item.status == 'merging' ||
        (item.status == 'downloading' &&
            (item.progress <= 0 || item.progress >= 89));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _thumbnail(
              item.thumbnail,
              key: ValueKey('download-thumbnail-${item.id}'),
              width: 52,
              height: 52,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xff111111),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    statusLabel,
                    style: TextStyle(
                      color: failed
                          ? const Color(0xffb42318)
                          : done
                          ? const Color(0xff15803d)
                          : const Color(0xff4b5563),
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
            if (active || paused)
              IconButton(
                tooltip: paused ? 'Resume download' : 'Pause download',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                onPressed: () => _toggleDownloadPause(item),
                icon: paused
                    ? SvgPicture.asset(
                        'assets/icons/play.svg',
                        key: ValueKey('play-${item.id}'),
                        width: 21,
                        height: 21,
                        colorFilter: const ColorFilter.mode(
                          Color(0xff4b5563),
                          BlendMode.srcIn,
                        ),
                      )
                    : const Icon(
                        Icons.pause_rounded,
                        size: 20,
                        color: Color(0xff4b5563),
                      ),
              ),
            if (done && item.location.isNotEmpty)
              IconButton(
                key: ValueKey('download-play-${item.id}'),
                tooltip: 'Play download',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                onPressed: () => _playDownload(item),
                icon: SvgPicture.asset(
                  'assets/icons/play.svg',
                  width: 21,
                  height: 21,
                  colorFilter: const ColorFilter.mode(
                    Color(0xff4b5563),
                    BlendMode.srcIn,
                  ),
                ),
              ),
            IconButton(
              tooltip: active || paused
                  ? 'Cancel download'
                  : 'Remove from history',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              onPressed: () => _removeDownload(item),
              icon: SvgPicture.asset(
                'assets/icons/remove.svg',
                key: ValueKey('remove-${item.id}'),
                width: 21,
                height: 21,
                colorFilter: const ColorFilter.mode(
                  Color(0xff4b5563),
                  BlendMode.srcIn,
                ),
              ),
            ),
          ],
        ),
        if (!done) ...[
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(25),
            child: LinearProgressIndicator(
              value: failed
                  ? 0
                  : indeterminateProgress
                  ? null
                  : item.progress / 100,
              minHeight: 8,
              backgroundColor: const Color(0xffdeded8),
              color: failed ? const Color(0xffd92d20) : const Color(0xff0fd600),
            ),
          ),
        ],
        if (item.error.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              item.error,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xffb42318), fontSize: 10),
            ),
          ),
      ],
    );
  }

  Widget _buildError() => const SizedBox.shrink();

  Widget _buildBottomBar() {
    const labels = ['HOME', 'DOWNLOADS', 'WEBSITE'];
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: SizedBox(
        width: double.infinity,
        child: Container(
          key: const ValueKey('main-bottom-bar'),
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Palette.glass,
            borderRadius: BorderRadius.circular(70),
            border: Border.all(color: Palette.line),
            boxShadow: const [
              BoxShadow(
                color: Color(0x59000000),
                blurRadius: 18,
                offset: Offset(0, 8),
              ),
              BoxShadow(
                color: Color(0x59ffffff),
                blurRadius: 0,
                offset: Offset(0, 1),
                spreadRadius: -1,
              ),
            ],
          ),
          child: Row(
            children: List.generate(labels.length, (index) {
              final selected = index < 2 && _tabIndex == index;
              final Widget icon;
              if (index == 0) {
                icon = Lottie.asset(
                  'assets/animations/discover.json',
                  key: const ValueKey('nav-home-icon'),
                  controller: _homeIconController,
                  width: 28,
                  height: 28,
                  onLoaded: (composition) {
                    _homeIconController.duration = composition.duration;
                    _homeIconController.value = 1;
                  },
                );
              } else if (index == 1) {
                icon = Lottie.asset(
                  'assets/animations/downloads.json',
                  key: const ValueKey('nav-downloads-icon'),
                  controller: _downloadsIconController,
                  width: 28,
                  height: 28,
                  onLoaded: (composition) {
                    _downloadsIconController.duration = composition.duration;
                    _downloadsIconController.value = 1;
                  },
                );
              } else {
                icon = SvgPicture.asset(
                  'assets/icons/w.svg',
                  key: const ValueKey('nav-website-icon'),
                  width: 28,
                  height: 28,
                  colorFilter: ColorFilter.mode(
                    selected ? Colors.black : const Color(0xff424242),
                    BlendMode.srcIn,
                  ),
                );
              }
              final displayedIcon = ColorFiltered(
                colorFilter: ColorFilter.mode(
                  selected ? Colors.black : Colors.white,
                  BlendMode.modulate,
                ),
                child: icon,
              );
              return Expanded(
                child: InkWell(
                  key: ValueKey('nav-${labels[index].toLowerCase()}'),
                  onTap: () {
                    if (index == 2) {
                      unawaited(_openWebsite());
                    } else {
                      setState(() => _tabIndex = index);
                      final controller = index == 0
                          ? _homeIconController
                          : _downloadsIconController;
                      controller.forward(from: 0);
                    }
                  },
                  child: AnimatedContainer(
                    key: ValueKey('nav-${labels[index].toLowerCase()}-fill'),
                    duration: const Duration(milliseconds: 180),
                    margin: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(70),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        displayedIcon,
                        const SizedBox(height: 3),
                        Text(
                          labels[index],
                          style: TextStyle(
                            color: selected
                                ? Colors.black
                                : const Color(0xff424242),
                            fontFamily: 'Bricolage Grotesque',
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  Future<void> _openWebsite() async {
    try {
      await _methods.invokeMethod<void>('openUrl', {
        'url': 'https://naiveextra.site',
      });
    } on PlatformException catch (error) {
      if (mounted) _showMessage(error.message ?? 'Could not open the website.');
    }
  }

  Future<void> _playDownload(DownloadEntry item) async {
    try {
      await _methods.invokeMethod<void>('openDownload', {
        'location': item.location,
        'title': item.title,
      });
    } on PlatformException catch (error) {
      if (mounted) {
        _showMessage(error.message ?? 'Could not play this download.');
      }
    }
  }

  Widget _glassCard({
    Key? key,
    required Widget child,
    required EdgeInsets padding,
    double borderRadius = 3.5,
  }) {
    return Container(
      key: key,
      padding: padding,
      decoration: BoxDecoration(
        color: Palette.glass,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: Palette.line),
        boxShadow: const [
          BoxShadow(
            color: Color(0x59000000),
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
          BoxShadow(
            color: Color(0x59ffffff),
            blurRadius: 0,
            offset: Offset(0, 1),
            spreadRadius: -1,
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _panel({
    required Widget child,
    EdgeInsets margin = EdgeInsets.zero,
    EdgeInsets padding = const EdgeInsets.all(9),
  }) {
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xf5f2f2f4),
        border: Border.all(color: const Color(0x4d4f4f4f)),
        borderRadius: BorderRadius.circular(13),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _thumbnail(
    String url, {
    Key? key,
    required double width,
    required double height,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10.5),
      child: SizedBox(
        key: key,
        width: width,
        height: height,
        child: url.isEmpty
            ? const ColoredBox(
                color: Color(0x1affffff),
                child: Icon(Icons.play_arrow_rounded, color: Colors.white),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const ColoredBox(
                  color: Color(0x1affffff),
                  child: Icon(Icons.play_arrow_rounded, color: Colors.white),
                ),
              ),
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

class _SourceLogo extends StatelessWidget {
  const _SourceLogo({required this.asset, required this.name});

  final String asset;
  final String name;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      asset,
      width: 25,
      height: 25,
      fit: BoxFit.contain,
      semanticLabel: name,
    );
  }
}

class FormatPicker extends StatefulWidget {
  const FormatPicker({
    required this.video,
    required this.onDownload,
    super.key,
  });

  final VideoDetails video;
  final ValueChanged<VideoFormat> onDownload;

  @override
  State<FormatPicker> createState() => _FormatPickerState();
}

class _FormatPickerState extends State<FormatPicker> {
  String _selectedTab = 'video';
  VideoFormat? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.video.formats
        .where((format) => format.kind == 'video')
        .firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final formats = widget.video.formats
        .where((format) => format.kind == _selectedTab)
        .toList();
    return SafeArea(
      top: false,
      child: DraggableScrollableSheet(
        initialChildSize: 0.64,
        minChildSize: 0.45,
        maxChildSize: 0.9,
        builder: (context, scrollController) => Container(
          decoration: const BoxDecoration(
            color: Color(0xffdcdbdb),
            borderRadius: BorderRadius.vertical(top: Radius.circular(3.5)),
            border: Border.fromBorderSide(BorderSide(color: Palette.line)),
          ),
          child: Column(
            children: [
              Container(
                width: 35,
                height: 4.5,
                margin: const EdgeInsets.only(top: 7),
                decoration: BoxDecoration(
                  color: const Color(0x77272727),
                  borderRadius: BorderRadius.circular(87),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 14, 10.5),
                child: Row(
                  children: [
                    _thumbnail(widget.video.thumbnail, width: 102, height: 62),
                    const SizedBox(width: 10.5),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.video.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            [
                              widget.video.author,
                              _duration(widget.video.duration),
                            ].where((part) => part.isNotEmpty).join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xff4b5563),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Container(
                  height: 38,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0x17111827),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: ['video', 'audio'].map((tab) {
                      final selected = _selectedTab == tab;
                      return Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _selectedTab = tab;
                            _selected = widget.video.formats
                                .where((format) => format.kind == tab)
                                .firstOrNull;
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected
                                  ? Colors.white
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tab == 'video' ? 'Video' : 'Audio',
                              style: TextStyle(
                                color: selected
                                    ? const Color(0xff111827)
                                    : const Color(0xff4b5563),
                                fontWeight: FontWeight.w600,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              Expanded(
                child: formats.isEmpty
                    ? const Center(
                        child: Text(
                          'No formats found.',
                          style: TextStyle(color: Color(0xff374151)),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                        itemCount: formats.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 5),
                        itemBuilder: (context, index) {
                          final format = formats[index];
                          final selected = _selected == format;
                          return Material(
                            color: selected
                                ? const Color(0xfff5f5f5)
                                : const Color(0xffeeeeee),
                            borderRadius: BorderRadius.circular(3.5),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(3.5),
                              onTap: () => setState(() => _selected = format),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      selected
                                          ? Icons.radio_button_checked
                                          : Icons.radio_button_off,
                                      color: selected
                                          ? const Color(0xff111827)
                                          : const Color(0xff6b7280),
                                      size: 19,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        format.label,
                                        style: const TextStyle(
                                          color: Color(0xff111827),
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    if (format.sizeBytes != null)
                                      Text(
                                        _fileSize(format.sizeBytes!),
                                        style: const TextStyle(
                                          color: Color(0xff6b7280),
                                          fontSize: 10,
                                        ),
                                      ),
                                    if (index == 0)
                                      const Padding(
                                        padding: EdgeInsets.only(left: 7),
                                        child: Icon(
                                          Icons.verified_rounded,
                                          size: 17,
                                          color: Color(0xff35a86b),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: _selected == null
                            ? null
                            : () => widget.onDownload(_selected!),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xff111827),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(3.5),
                          ),
                        ),
                        child: const Text('Download'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _thumbnail(
    String url, {
    required double width,
    required double height,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10.5),
      child: SizedBox(
        width: width,
        height: height,
        child: url.isEmpty
            ? const ColoredBox(
                color: Color(0x1a000000),
                child: Icon(Icons.play_arrow_rounded),
              )
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const ColoredBox(
                  color: Color(0x1a000000),
                  child: Icon(Icons.play_arrow_rounded),
                ),
              ),
      ),
    );
  }
}

String _duration(int? seconds) {
  if (seconds == null || seconds <= 0) return '';
  final duration = Duration(seconds: seconds);
  final minutes = duration.inMinutes;
  final remainingSeconds = duration.inSeconds % 60;
  if (duration.inHours > 0) {
    return '${duration.inHours}:${(minutes % 60).toString().padLeft(2, '0')}:${remainingSeconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${remainingSeconds.toString().padLeft(2, '0')}';
}

String _fileSize(int bytes) {
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
