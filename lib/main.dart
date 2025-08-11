import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:io';

void main() {
  runApp(YouTubeDownloaderApp());
}

class YouTubeDownloaderApp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YouTube Downloader',
      theme: ThemeData(
        primarySwatch: Colors.red,
        brightness: Brightness.light,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        primarySwatch: Colors.red,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
      home: DownloaderHomePage(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class DownloaderHomePage extends StatefulWidget {
  @override
  _DownloaderHomePageState createState() => _DownloaderHomePageState();
}

class _DownloaderHomePageState extends State<DownloaderHomePage>
    with TickerProviderStateMixin {
  final TextEditingController _urlController = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final YoutubeExplode _yt = YoutubeExplode();

  bool _isLoading = false;
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  String _status = '';
  Video? _video;
  StreamManifest? _streamManifest;

  late AnimationController _animationController;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: Duration(milliseconds: 1500),
      vsync: this,
    );
    _animation = CurvedAnimation(
      parent: _animationController,
      curve: Curves.easeInOut,
    );
    _animationController.repeat(reverse: true);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _animationController.dispose();
    _yt.close();
    super.dispose();
  }

  // Validate YouTube URL
  bool _isValidYouTubeUrl(String url) {
    final regExp = RegExp(
      r'^https?:\/\/(?:www\.)?(?:youtube\.com\/watch\?v=|youtu\.be\/)[\w-]+',
      caseSensitive: false,
    );
    return regExp.hasMatch(url);
  }

  // Fetch video information using youtube_explode_dart
  Future<void> _fetchVideoInfo() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _status = 'Fetching video information...';
      _video = null;
      _streamManifest = null;
    });

    try {
      // Get video information
      final video = await _yt.videos.get(_urlController.text);
      final manifest = await _yt.videos.streamsClient.getManifest(video.id);

      setState(() {
        _video = video;
        _streamManifest = manifest;
        _status = 'Video information loaded successfully';
      });
    } catch (e) {
      setState(() {
        _status = 'Error: ${e.toString()}';
      });
      _showErrorDialog('Failed to fetch video information: ${e.toString()}');
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  // Request storage permissions
  Future<bool> _requestStoragePermission() async {
    if (Platform.isAndroid) {
      // For Android 13+ (API 33+)
      if (await Permission.manageExternalStorage.request().isGranted) {
        return true;
      }

      // Fallback for older Android versions
      final storagePermission = await Permission.storage.request();
      if (storagePermission.isGranted) {
        return true;
      }

      // Try alternative permissions
      final photos = await Permission.photos.request();
      final videos = await Permission.videos.request();

      return photos.isGranted || videos.isGranted || storagePermission.isGranted;
    }
    return true; // iOS doesn't need explicit storage permission
  }

  // Get Downloads directory
  Future<Directory> _getDownloadsDirectory() async {
    if (Platform.isAndroid) {
      // Try to access the public Downloads directory
      Directory? downloadsDir = Directory('/storage/emulated/0/Download');
      if (await downloadsDir.exists()) {
        return downloadsDir;
      }

      // Fallback to app's external storage
      final externalDir = await getExternalStorageDirectory();
      final downloadDir = Directory('${externalDir!.path}/Downloads');
      if (!await downloadDir.exists()) {
        await downloadDir.create(recursive: true);
      }
      return downloadDir;
    } else {
      // iOS - use documents directory
      final documentsDir = await getApplicationDocumentsDirectory();
      final downloadDir = Directory('${documentsDir.path}/Downloads');
      if (!await downloadDir.exists()) {
        await downloadDir.create(recursive: true);
      }
      return downloadDir;
    }
  }

  // Sanitize filename
  String _sanitizeFileName(String fileName) {
    // First clean the filename
    String cleanName = fileName
        .replaceAll(RegExp(r'[<>:"/\\|?*]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    // Then safely truncate if needed
    if (cleanName.length > 80) {
      cleanName = cleanName.substring(0, 80);
    }

    // Ensure we have a valid filename
    if (cleanName.isEmpty) {
      cleanName = 'video_${DateTime.now().millisecondsSinceEpoch}';
    }

    return cleanName;
  }

  // Download video with selected quality
  Future<void> _downloadVideo(String quality) async {
    if (_streamManifest == null || _video == null) return;

    // Request storage permission
    final hasPermission = await _requestStoragePermission();
    if (!hasPermission) {
      _showErrorDialog('Storage permission is required to download videos');
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.0;
      _status = 'Preparing download...';
    });

    try {
      StreamInfo? streamInfo;
      String fileExtension;

      // Select appropriate stream based on quality
      if (quality == 'Audio Only') {
        final audioStreams = _streamManifest!.audioOnly;
        if (audioStreams.isNotEmpty) {
          streamInfo = audioStreams.first;
          for (var stream in audioStreams) {
            if (stream.bitrate.bitsPerSecond > streamInfo!.bitrate.bitsPerSecond) {
              streamInfo = stream;
            }
          }
        }
        fileExtension = '.mp3';
      } else {
        // Try to get video with audio (muxed streams)
        final muxedStreams = _streamManifest!.muxed;
        if (muxedStreams.isNotEmpty) {
          if (quality == '720p HD') {
            streamInfo = muxedStreams.where((s) => s.videoQuality.toString().contains('720')).firstOrNull;
          } else if (quality == '480p') {
            streamInfo = muxedStreams.where((s) => s.videoQuality.toString().contains('480')).firstOrNull;
          } else if (quality == '360p') {
            streamInfo = muxedStreams.where((s) => s.videoQuality.toString().contains('360')).firstOrNull;
          }

          // Fallback to highest quality muxed stream
          if (streamInfo == null && muxedStreams.isNotEmpty) {
            streamInfo = muxedStreams.first;
            for (var stream in muxedStreams) {
              final currentStream = streamInfo as MuxedStreamInfo;
              if (stream.videoResolution.height > currentStream.videoResolution.height) {
                streamInfo = stream;
              }
            }
          }
        } else {
          // Fallback to video-only streams
          final videoStreams = _streamManifest!.videoOnly;
          if (videoStreams.isNotEmpty) {
            if (quality == '720p HD') {
              streamInfo = videoStreams.where((s) => s.videoQuality.toString().contains('720')).firstOrNull;
            } else if (quality == '480p') {
              streamInfo = videoStreams.where((s) => s.videoQuality.toString().contains('480')).firstOrNull;
            } else if (quality == '360p') {
              streamInfo = videoStreams.where((s) => s.videoQuality.toString().contains('360')).firstOrNull;
            }

            // Fallback to highest quality video stream
            if (streamInfo == null) {
              streamInfo = videoStreams.first;
              for (var stream in videoStreams) {
                final currentStream = streamInfo as VideoOnlyStreamInfo;
                if (stream.videoResolution.height > currentStream.videoResolution.height) {
                  streamInfo = stream;
                }
              }
            }
          }
        }
        fileExtension = '.mp4';
      }

      if (streamInfo == null) {
        throw Exception('No suitable stream found for the selected quality');
      }

      // Get download directory and create file
      final downloadsDir = await _getDownloadsDirectory();
      final fileName = _sanitizeFileName(_video!.title);
      final file = File('${downloadsDir.path}/$fileName$fileExtension');

      setState(() {
        _status = 'Starting download...';
      });

      // Download the stream
      final stream = _yt.videos.streamsClient.get(streamInfo);
      final fileStream = file.openWrite();

      int downloaded = 0;
      final totalBytes = streamInfo.size.totalBytes;

      // Add safety check for totalBytes
      if (totalBytes <= 0) {
        throw Exception('Invalid stream size');
      }

      await for (final chunk in stream) {
        downloaded += chunk.length;
        fileStream.add(chunk);

        // Calculate progress safely
        final progress = downloaded / totalBytes;
        if (progress >= 0 && progress <= 1) {
          setState(() {
            _downloadProgress = progress;
            _status = 'Downloading... ${(progress * 100).toInt()}%';
          });
        }
      }

      await fileStream.close();

      setState(() {
        _status = 'Download completed! Saved to Downloads folder';
      });

      _showSuccessDialog('Video downloaded successfully!\n\nFile: $fileName$fileExtension\nLocation: ${downloadsDir.path}');
    } catch (e) {
      setState(() {
        _status = 'Download failed: ${e.toString()}';
      });

      // More detailed error information
      print('Download error details: $e');
      if (e is RangeError) {
        _showErrorDialog('File name error: ${e.toString()}\n\nTry with a different video or check the video title for special characters.');
      } else {
        _showErrorDialog('Download failed: ${e.toString()}');
      }
    } finally {
      setState(() {
        _isDownloading = false;
        _downloadProgress = 0.0;
      });
    }
  }

  // Format duration
  String _formatDuration(Duration? duration) {
    if (duration == null) return 'Unknown';

    String twoDigits(int n) => n.toString().padLeft(2, '0');
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));

    if (duration.inHours > 0) {
      return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
    }
    return "$twoDigitMinutes:$twoDigitSeconds";
  }

  // Format view count
  String _formatViewCount(int? viewCount) {
    if (viewCount == null) return 'Unknown views';

    if (viewCount >= 1000000) {
      return '${(viewCount / 1000000).toStringAsFixed(1)}M views';
    } else if (viewCount >= 1000) {
      return '${(viewCount / 1000).toStringAsFixed(1)}K views';
    }
    return '$viewCount views';
  }

  // Paste from clipboard
  Future<void> _pasteFromClipboard() async {
    final clipboardData = await Clipboard.getData(Clipboard.kTextPlain);
    if (clipboardData?.text != null) {
      _urlController.text = clipboardData!.text!;
    }
  }

  // Clear input
  void _clearInput() {
    _urlController.clear();
    setState(() {
      _video = null;
      _streamManifest = null;
      _status = '';
    });
  }

  // Show error dialog
  void _showErrorDialog(String message) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.error, color: Colors.red),
            SizedBox(width: 8),
            Text('Error'),
          ],
        ),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('OK'),
          ),
        ],
      ),
    );
  }

  // Show success dialog
  void _showSuccessDialog(String message) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.check_circle, color: Colors.green),
            SizedBox(width: 8),
            Text('Success'),
          ],
        ),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(Icons.download, color: Colors.white),
            SizedBox(width: 8),
            Text('YouTube Downloader'),
          ],
        ),
        backgroundColor: Colors.red[600],
        elevation: 4,
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // URL Input Section
              Card(
                elevation: 4,
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Enter YouTube URL',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      SizedBox(height: 16),
                      TextFormField(
                        controller: _urlController,
                        decoration: InputDecoration(
                          hintText: 'https://www.youtube.com/watch?v=...',
                          prefixIcon: Icon(Icons.link),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: Icon(Icons.paste),
                                onPressed: _pasteFromClipboard,
                                tooltip: 'Paste from clipboard',
                              ),
                              IconButton(
                                icon: Icon(Icons.clear),
                                onPressed: _clearInput,
                                tooltip: 'Clear',
                              ),
                            ],
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return 'Please enter a YouTube URL';
                          }
                          if (!_isValidYouTubeUrl(value)) {
                            return 'Please enter a valid YouTube URL';
                          }
                          return null;
                        },
                        maxLines: 2,
                        minLines: 1,
                      ),
                      SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: _isLoading ? null : _fetchVideoInfo,
                        icon: _isLoading
                            ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                            : Icon(Icons.search),
                        label: Text(_isLoading ? 'Loading...' : 'Get Video Info'),
                        style: ElevatedButton.styleFrom(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              SizedBox(height: 16),

              // Status Section
              if (_status.isNotEmpty)
                Card(
                  elevation: 2,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Row(
                      children: [
                        if (_isLoading || _isDownloading)
                          AnimatedBuilder(
                            animation: _animation,
                            builder: (context, child) {
                              return Transform.rotate(
                                angle: _animation.value * 2 * 3.14159,
                                child: Icon(Icons.refresh, color: Colors.blue),
                              );
                            },
                          )
                        else
                          Icon(
                            _status.startsWith('Error') ? Icons.error : Icons.info,
                            color: _status.startsWith('Error') ? Colors.red : Colors.blue,
                          ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _status,
                            style: TextStyle(
                              color: _status.startsWith('Error') ? Colors.red : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              SizedBox(height: 16),

              // Video Info Section
              if (_video != null)
                Card(
                  elevation: 4,
                  child: Column(
                    children: [
                      // Thumbnail
                      ClipRRect(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Image.network(
                            _video!.thumbnails.highResUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) {
                              return Container(
                                color: Colors.grey[300],
                                child: Icon(
                                  Icons.play_circle_outline,
                                  size: 64,
                                  color: Colors.grey[600],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _video!.title,
                              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(Icons.account_circle, size: 16),
                                SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    _video!.author,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Icon(Icons.access_time, size: 16),
                                SizedBox(width: 4),
                                Text(_formatDuration(_video!.duration)),
                              ],
                            ),
                            SizedBox(height: 4),
                            Row(
                              children: [
                                Icon(Icons.visibility, size: 16),
                                SizedBox(width: 4),
                                Text(_formatViewCount(_video!.engagement.viewCount)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

              SizedBox(height: 16),

              // Download Section
              if (_video != null && _streamManifest != null)
                Card(
                  elevation: 4,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Download Options',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        SizedBox(height: 16),

                        // Quality buttons
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _buildQualityButton('720p HD', Icons.hd),
                            _buildQualityButton('480p', Icons.videocam),
                            _buildQualityButton('360p', Icons.video_library),
                            _buildQualityButton('Audio Only', Icons.audiotrack),
                          ],
                        ),

                        // Download progress
                        if (_isDownloading) ...[
                          SizedBox(height: 16),
                          LinearProgressIndicator(
                            value: _downloadProgress,
                            backgroundColor: Colors.grey[300],
                            valueColor: AlwaysStoppedAnimation<Color>(Colors.red),
                          ),
                          SizedBox(height: 8),
                          Text(
                            '${(_downloadProgress * 100).toInt()}%',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

              SizedBox(height: 32),

              // Footer
              Text(
                'Downloads are saved to your device\'s Downloads folder. Please respect YouTube\'s terms of service.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.grey[600],
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQualityButton(String quality, IconData icon) {
    return ElevatedButton.icon(
      onPressed: _isDownloading ? null : () => _downloadVideo(quality),
      icon: Icon(icon),
      label: Text(quality),
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.red[50],
        foregroundColor: Colors.red[700],
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );
  }
}