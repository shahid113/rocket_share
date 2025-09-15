import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:path_provider/path_provider.dart';
import 'package:mime/mime.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

enum NetworkStatus { disconnected, connecting, connected, error }

class FileTransfer {
  final String filename;
  int bytesReceived = 0;
  bool completed = false;
  String? error;
  String? filePath;
  final DateTime timestamp;

  FileTransfer(this.filename, {this.filePath}) : timestamp = DateTime.now();
}

class ServerService {
  static final ServerService _instance = ServerService._internal();
  factory ServerService() => _instance;
  ServerService._internal();

  late HttpServer _server;
  int _port = 8080;
  bool _isServerRunning = false;
  String? _hostId;
  String? _token;
  String _currentIp = '';
  String _networkName = '';
  NetworkStatus _networkStatus = NetworkStatus.disconnected;

  final Connectivity _connectivity = Connectivity();
  StreamSubscription<ConnectivityResult>? _connectivitySubscription;
  Timer? _networkWatcher;

  // Callbacks for UI updates
  Function(List<FileTransfer>)? onTransfersUpdated;
  Function(NetworkStatus, String, String)? onNetworkStatusChanged;
  Function(String?)? onQrDataUpdated;

  List<FileTransfer> transfers = [];

  Future<void> initialize() async {
    await _initializeHostId();
    await _startNetworkMonitoring();
  }

  Future<void> dispose() async {
    _networkWatcher?.cancel();
    _connectivitySubscription?.cancel();
    if (_isServerRunning) {
      await _stopServer();
    }
  }

  Future<void> _initializeHostId() async {
    final prefs = await SharedPreferences.getInstance();
    _hostId = prefs.getString('host_id');
    if (_hostId == null) {
      _hostId = const Uuid().v4();
      await prefs.setString('host_id', _hostId!);
    }
  }

  Future<void> _startNetworkMonitoring() async {
    await _checkNetworkConnectivity();
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      (ConnectivityResult result) async {
        await _checkNetworkConnectivity();
      },
    );
  }

  Future<void> _checkNetworkConnectivity() async {
    try {
      _updateNetworkStatus(NetworkStatus.connecting, _currentIp, _networkName);

      final connectivityResult = await _connectivity.checkConnectivity();

      if (connectivityResult == ConnectivityResult.none) {
        await _handleNetworkDisconnected();
        return;
      }

      final ip = await _getLocalIp();
      if (ip == '127.0.0.1' || ip.isEmpty) {
        await _handleNetworkDisconnected();
        return;
      }

      await _handleNetworkConnected(ip, connectivityResult);
    } catch (e) {
      _updateNetworkStatus(NetworkStatus.error, _currentIp, _networkName);
    }
  }

  Future<void> _handleNetworkDisconnected() async {
    if (_isServerRunning) {
      await _stopServer();
    }
    _updateNetworkStatus(NetworkStatus.disconnected, '', '');
    _updateQrData(null);
  }

  Future<void> _handleNetworkConnected(
      String ip, ConnectivityResult connectivityType) async {
    final networkChanged = ip != _currentIp;
    _currentIp = ip;
    _networkName = _getNetworkTypeName(connectivityType);

    _updateNetworkStatus(NetworkStatus.connected, _currentIp, _networkName);

    if (networkChanged && _isServerRunning) {
      await _stopServer();
    }
    await _startServer();
  }

  String _getNetworkTypeName(ConnectivityResult type) {
    switch (type) {
      case ConnectivityResult.wifi:
        return 'WiFi';
      case ConnectivityResult.ethernet:
        return 'Ethernet';
      case ConnectivityResult.mobile:
        return 'Mobile Data';
      case ConnectivityResult.vpn:
        return 'VPN';
      default:
        return 'Unknown';
    }
  }

  Future<void> _startServer() async {
    if (_isServerRunning || _networkStatus != NetworkStatus.connected) {
      return;
    }

    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, _port);
      _isServerRunning = true;
      _generateNewToken();
      _updateQrData(_currentIp);

      _server.listen(_handleRequest);
    } catch (e) {
      _updateNetworkStatus(NetworkStatus.error, _currentIp, _networkName);
    }
  }

  Future<void> _stopServer() async {
    if (_isServerRunning) {
      await _server.close();
      _isServerRunning = false;
    }
  }

  void _generateNewToken() {
    final rand = Random.secure();
    final bytes = List<int>.generate(16, (_) => rand.nextInt(256));
    _token = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  void _updateQrData(String? ip) {
    if (ip == null || ip.isEmpty || _hostId == null || _token == null) {
      onQrDataUpdated?.call(null);
      return;
    }

    final url = Uri(
      scheme: 'http',
      host: ip,
      port: _port,
      path: '/',
      queryParameters: {'id': _hostId, 'token': _token},
    ).toString();

    onQrDataUpdated?.call(url);
  }

  void _updateNetworkStatus(
      NetworkStatus status, String ip, String networkName) {
    _networkStatus = status;
    _currentIp = ip;
    _networkName = networkName;
    onNetworkStatusChanged?.call(status, ip, networkName);
  }

  Future<String> _getLocalIp() async {
    try {
      final interfaces = await NetworkInterface.list();

      for (var interface in interfaces) {
        if (interface.name.toLowerCase().contains('loopback') ||
            interface.name.toLowerCase().contains('vmware') ||
            interface.name.toLowerCase().contains('virtualbox')) {
          continue;
        }

        for (var addr in interface.addresses) {
          if (addr.type == InternetAddressType.IPv4 &&
              !addr.isLoopback &&
              _isValidLocalIp(addr.address)) {
            return addr.address;
          }
        }
      }
    } catch (e) {
      print('Error getting local IP: $e');
    }
    return '';
  }

  bool _isValidLocalIp(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4) return false;

    final first = int.tryParse(parts[0]) ?? 0;
    final second = int.tryParse(parts[1]) ?? 0;

    return (first == 10) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      if (request.uri.path == '/' && request.method == 'GET') {
        _serveUploadPage(request);
      } else if (request.uri.path == '/upload' && request.method == 'POST') {
        final id = request.uri.queryParameters['id'];
        final token = request.uri.queryParameters['token'];
        if (id == null || token == null || id != _hostId || token != _token) {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write('Forbidden: invalid host id or token.');
          await request.response.close();
          return;
        }
        await _handleFileUpload(request);
      } else if (request.uri.path.startsWith('/downloads/') &&
          request.method == 'GET') {
        await _handleFileDownload(request);
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('Not Found');
        await request.response.close();
      }
    } catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
      request.response.write('Internal server error: $e');
      await request.response.close();
    }
  }

  void _serveUploadPage(HttpRequest request) {
    final id = _hostId ?? '';
    final token = _token ?? '';
    final uploadAction =
        '/upload?id=${Uri.encodeComponent(id)}&token=${Uri.encodeComponent(token)}';

    request.response.headers.contentType = ContentType.html;
    request.response.write(_getUploadPageHtml(uploadAction, _networkName, id));
    request.response.close();
  }

  String _getUploadPageHtml(
      String uploadAction, String networkName, String hostId) {
    return ''' <!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Rocket Share</title>
  <style>
    body {
      font-family: "Segoe UI", Arial, sans-serif;
      background: linear-gradient(135deg, #667eea 0%, #764ba2 100%);
      margin: 0;
      min-height: 100vh;
    }

    header {
      background: rgba(255, 255, 255, 0.95);
      backdrop-filter: blur(10px);
      color: #333;
      padding: 20px;
      font-size: 1.4rem;
      font-weight: 700;
      text-align: center;
      box-shadow: 0 4px 20px rgba(0,0,0,0.1);
    }

    .app-container {
      margin: 30px auto;
      max-width: 600px;
      padding: 0 20px;
    }

    .card {
      background: rgba(255, 255, 255, 0.95);
      backdrop-filter: blur(15px);
      border-radius: 20px;
      padding: 30px;
      box-shadow: 0 8px 32px rgba(0,0,0,0.1);
      margin-bottom: 20px;
      border: 1px solid rgba(255,255,255,0.2);
    }

    h2 {
      font-size: 1.3rem;
      margin-bottom: 15px;
      color: #2c3e50;
      font-weight: 600;
    }

    .small {
      font-size: 0.95rem;
      color: #666;
      margin-bottom: 25px;
      padding: 10px;
      background: #f8f9fa;
      border-radius: 8px;
      border-left: 4px solid #2196F3;
    }

    .file-input {
      margin-bottom: 20px;
      position: relative;
    }

    input[type="file"] {
      display: none;
    }

    .custom-file-label {
      display: flex;
      align-items: center;
      justify-content: center;
      border: 2px dashed #ccc;
      border-radius: 15px;
      padding: 50px 20px;
      background: linear-gradient(145deg, #f0f2f5, #ffffff);
      color: #666;
      font-size: 1rem;
      cursor: pointer;
      transition: all 0.3s ease;
      text-align: center;
      min-height: 100px;
      position: relative;
    }

    .custom-file-label:hover {
      border-color: #2196F3;
      background: linear-gradient(145deg, #e3f2fd, #f8f9fa);
      transform: translateY(-2px);
    }

    .upload-button {
      display: block;
      width: 100%;
      background: linear-gradient(145deg, #2196F3, #1976D2);
      color: white;
      font-size: 1.1rem;
      font-weight: 600;
      padding: 15px;
      border: none;
      border-radius: 12px;
      cursor: pointer;
      transition: all 0.3s ease;
      box-shadow: 0 4px 15px rgba(33, 150, 243, 0.3);
    }

    .upload-button:hover:enabled {
      background: linear-gradient(145deg, #1976D2, #1565C0);
      transform: translateY(-2px);
      box-shadow: 0 6px 20px rgba(33, 150, 243, 0.4);
    }

    .upload-button:disabled {
      background: #90CAF9;
      cursor: not-allowed;
      transform: none;
      box-shadow: none;
    }

    #progress {
      margin-top: 25px;
      display: none;
      text-align: center;
    }

    .progress-bar {
      width: 100%;
      height: 16px;
      background: #e0e0e0;
      border-radius: 12px;
      overflow: hidden;
      margin-bottom: 15px;
      box-shadow: inset 0 2px 4px rgba(0,0,0,0.1);
    }

    .progress-bar-fill {
      height: 100%;
      background: linear-gradient(90deg, #4CAF50, #66BB6A);
      width: 0%;
      transition: width 0.3s ease;
      border-radius: 12px;
    }

    footer {
      text-align: center;
      font-size: 0.9rem;
      color: rgba(255,255,255,0.8);
      padding: 30px 20px;
      margin-top: 40px;
    }

    footer a {
      color: rgba(255,255,255,0.9);
      text-decoration: none;
      font-weight: 500;
    }

    footer a:hover {
      text-decoration: underline;
    }

    @media (max-width: 600px) {
      .app-container {
        margin: 20px auto;
        padding: 0 15px;
      }
      
      .card {
        padding: 20px;
      }
    }
  </style>
</head>
<body>
  <header>🚀 Rocket Share</header>

  <main class="app-container">
    <div class="card">
      <h2>📁 Upload File</h2>
      <p class="small">📡 Connected to: <strong>$_networkName</strong> | Host ID: <strong>$_hostId</strong></p>

      <form id="uploadForm" action="$uploadAction" method="post" enctype="multipart/form-data">
        <div class="file-input">
          <label for="fileInput" class="custom-file-label" id="fileLabel">
            📎 Choose File or Drop Here<br>
            <small style="font-size: 0.85em; opacity: 0.7;">(No file chosen)</small>
          </label>
          <input type="file" id="fileInput" name="file">
        </div>
        <button type="submit" class="upload-button" id="sendButton">🚀 Send File</button>
      </form>

      <div id="progress">
        <h3>📤 Uploading...</h3>
        <div class="progress-bar">
          <div class="progress-bar-fill" id="progressBar"></div>
        </div>
        <p id="progressText">0%</p>
      </div>
    </div>
  </main>

  <footer>
    Developed by Shahid (M.Tech CSE IIITG) • <a href="https://www.instagram.com/shahid.ig_/" target="_blank">Instagram</a>
  </footer>

  <script>
    const uploadForm = document.getElementById('uploadForm');
    const fileInput = document.getElementById('fileInput');
    const fileLabel = document.getElementById('fileLabel');
    const progress = document.getElementById('progress');
    const progressBar = document.getElementById('progressBar');
    const progressText = document.getElementById('progressText');
    const sendButton = document.getElementById('sendButton');
    const maxFileSize = 1073741824; // 1GB in bytes

    fileInput.addEventListener('change', function() {
      if (this.files && this.files.length > 0) {
        const file = this.files[0];
        const fileName = file.name;
        const fileSize = file.size;
        const fileSizeMB = (fileSize / 1024 / 1024).toFixed(2);
        
        if (fileSize > maxFileSize) {
          alert('⚠️ File size exceeds 1GB limit. Please select a smaller file.');
          this.value = '';
          fileLabel.innerHTML = '📎 Choose File or Drop Here<br><small style="font-size: 0.85em; opacity: 0.7;">(No file chosen)</small>';
          return;
        }
        
        fileLabel.innerHTML = `📎 Selected: <strong>\${fileName}</strong><br><small style="font-size: 0.85em; opacity: 0.7;">(\${fileSizeMB} MB)</small>`;
      } else {
        fileLabel.innerHTML = '📎 Choose File or Drop Here<br><small style="font-size: 0.85em; opacity: 0.7;">(No file chosen)</small>';
      }
    });

    // Drag and drop functionality
    fileLabel.addEventListener('dragover', function(e) {
      e.preventDefault();
      this.style.borderColor = '#2196F3';
      this.style.background = 'linear-gradient(145deg, #e3f2fd, #f0f8ff)';
    });

    fileLabel.addEventListener('dragleave', function(e) {
      e.preventDefault();
      this.style.borderColor = '#ccc';
      this.style.background = 'linear-gradient(145deg, #f0f2f5, #ffffff)';
    });

    fileLabel.addEventListener('drop', function(e) {
      e.preventDefault();
      this.style.borderColor = '#ccc';
      this.style.background = 'linear-gradient(145deg, #f0f2f5, #ffffff)';
      
      const files = e.dataTransfer.files;
      if (files.length > 0) {
        const file = files[0];
        if (file.size > maxFileSize) {
          alert('⚠️ File size exceeds 1GB limit. Please select a smaller file.');
          return;
        }
        fileInput.files = files;
        fileInput.dispatchEvent(new Event('change', { bubbles: true }));
      }
    });

    uploadForm.onsubmit = function(e) {
      e.preventDefault();

      if (!fileInput.files.length) {
        alert('⚠️ Please select a file before sending');
        return;
      }

      const file = fileInput.files[0];
      if (file.size > maxFileSize) {
        alert('⚠️ File size exceeds 1GB limit. Please select a smaller file.');
        return;
      }

      sendButton.disabled = true;
      sendButton.textContent = '📤 Uploading...';

      const formData = new FormData();
      formData.append('file', fileInput.files[0]);

      const xhr = new XMLHttpRequest();
      xhr.open('POST', uploadForm.action, true);

      xhr.upload.onprogress = function(event) {
        if (event.lengthComputable) {
          const percent = Math.round((event.loaded * 100) / event.total);
          progress.style.display = 'block';
          progressBar.style.width = percent + '%';
          progressText.textContent = percent + '%';
        }
      };

      xhr.onload = function() {
        if (xhr.status >= 200 && xhr.status < 300) {
          alert('✅ File uploaded successfully!');
          fileInput.value = '';
          fileLabel.innerHTML = '📎 Choose File or Drop Here<br><small style="font-size: 0.85em; opacity: 0.7;">(No file chosen)</small>';
        } else {
          alert('❌ Upload failed: ' + xhr.responseText);
        }
        resetUI();
      };

      xhr.onerror = function() {
        alert('❌ Upload error occurred');
        resetUI();
      };

      xhr.send(formData);
    };

    function resetUI() {
      progress.style.display = 'none';
      progressBar.style.width = '0%';
      progressText.textContent = '0%';
      sendButton.disabled = false;
      sendButton.textContent = '🚀 Send File';
    }
  </script>
</body>
</html>
''';
  }

Future<void> _handleFileUpload(HttpRequest request) async {
  try {
    final contentType = request.headers.contentType;
    if (contentType == null || !contentType.mimeType.contains('multipart')) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write('Bad request: Expected multipart/form-data');
      await request.response.close();
      return;
    }

    final boundary = contentType.parameters['boundary'];
    if (boundary == null) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write('Bad request: missing boundary');
      await request.response.close();
      return;
    }

    final transformer = MimeMultipartTransformer(boundary);
    final parts = request.cast<List<int>>().transform(transformer);
    const maxFileSize = 1073741824; // 1GB in bytes

    await for (MimeMultipart part in parts) {
      final contentDisposition = part.headers['content-disposition'];
      if (contentDisposition == null) continue;

      final disposition = HeaderValue.parse(contentDisposition);
      final filename = disposition.parameters['filename'];
      if (filename == null) continue;

      final downloadDir = await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
      final separator = Platform.isWindows ? '\\' : '/';

      // Generate unique filename to avoid overwriting
      String uniqueFilePath = await _getUniqueFilePath(downloadDir.path, filename, separator);
      final transfer = FileTransfer(filename, filePath: uniqueFilePath);

      transfers.insert(0, transfer);
      onTransfersUpdated?.call(transfers);

      try {
        final file = File(uniqueFilePath);
        final sink = file.openWrite();
        int totalBytesReceived = 0;

        await for (var chunk in part) {
          totalBytesReceived += chunk.length;
          if (totalBytesReceived > maxFileSize) {
            await sink.close();
            await file.delete();
            transfer.error = 'File size exceeds 1GB limit';
            onTransfersUpdated?.call(transfers);
            request.response.statusCode = HttpStatus.requestEntityTooLarge;
            request.response.write('Error: File size exceeds 1GB limit');
            await request.response.close();
            return;
          }
          sink.add(chunk);
          transfer.bytesReceived += chunk.length;
          onTransfersUpdated?.call(transfers);
        }

        await sink.close();
        transfer.completed = true;
        onTransfersUpdated?.call(transfers);

        request.response.write('File uploaded successfully!');
      } catch (e) {
        transfer.error = e.toString();
        onTransfersUpdated?.call(transfers);
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.write('Error saving file: $e');
      }
    }
  } catch (e) {
    request.response.statusCode = HttpStatus.internalServerError;
    request.response.write('Error uploading file: $e');
  }
  await request.response.close();
}


Future<String> _getUniqueFilePath(String dirPath, String filename, String separator) async {
  final file = File('$dirPath$separator$filename');
  if (!await file.exists()) {
    return file.path;
  }

  // Split filename into name and extension
  final extension = filename.contains('.') ? '.${filename.split('.').last}' : '';
  final nameWithoutExtension = filename.contains('.')
      ? filename.substring(0, filename.lastIndexOf('.'))
      : filename;

  int counter = 1;
  String newFilePath;
  do {
    counter++;
    final newFilename = '$nameWithoutExtension($counter)$extension';
    newFilePath = '$dirPath$separator$newFilename';
  } while (await File(newFilePath).exists());

  return newFilePath;
}

  Future<void> _handleFileDownload(HttpRequest request) async {
    final filename = request.uri.pathSegments.last;
    final downloadDir = await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    final separator = Platform.isWindows ? '\\' : '/';
    final file = File('${downloadDir.path}$separator$filename');

    if (!await file.exists()) {
      request.response.statusCode = HttpStatus.notFound;
      request.response.write('File not found');
      await request.response.close();
      return;
    }

    request.response.headers.contentType = ContentType.binary;
    request.response.headers.add(
      'Content-Disposition',
      'attachment; filename="$filename"',
    );

    await file.openRead().pipe(request.response);
  }

  Future<void> refreshNetwork() async {
    _updateNetworkStatus(NetworkStatus.connecting, _currentIp, _networkName);
    await _checkNetworkConnectivity();
  }

  Future<void> deleteFile(FileTransfer transfer) async {
    if (transfer.filePath == null) return;

    try {
      final file = File(transfer.filePath!);
      if (await file.exists()) {
        await file.delete();
        transfers.remove(transfer);
        onTransfersUpdated?.call(transfers);
      }
    } catch (e) {
      print('Error deleting file: $e');
    }
  }

  Future<void> openFileInExplorer(String filePath) async {
    try {
      if (Platform.isWindows) {
        await Process.run('explorer', ['/select,', filePath]);
      } else {
        final dir = File(filePath).parent;
        await Process.run('open', [dir.path]);
      }
    } catch (e) {
      print('Could not open file location: $e');
    }
  }
}
