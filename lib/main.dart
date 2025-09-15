import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:url_launcher/url_launcher.dart';
import 'services/server_service.dart';
import 'widgets/network_status_widget.dart';
import 'widgets/transfer_history_card.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await windowManager.ensureInitialized();
  await windowManager.setTitle('Rocket Share');
  await windowManager.setMinimumSize(const Size(900, 700));
  await windowManager.center();

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Rocket Share',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        useMaterial3: true,
        cardTheme: CardTheme(
          elevation: 4,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ServerService _serverService = ServerService();
  NetworkStatus _networkStatus = NetworkStatus.disconnected;
  String _currentIp = '';
  String _networkName = '';
  String? _qrData;
  List<FileTransfer> _transfers = [];

  @override
  void initState() {
    super.initState();
    _initializeServerService();
  }

  @override
  void dispose() {
    _serverService.dispose();
    super.dispose();
  }

  void _initializeServerService() {
    _serverService.onNetworkStatusChanged = (status, ip, networkName) {
      setState(() {
        _networkStatus = status;
        _currentIp = ip;
        _networkName = networkName;
      });
    };

    _serverService.onQrDataUpdated = (qrData) {
      setState(() {
        _qrData = qrData;
      });
    };

    _serverService.onTransfersUpdated = (transfers) {
      setState(() {
        _transfers = transfers;
      });
    };

    _serverService.initialize();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  void _showSuccess(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  Future<void> _instagram() async {
    const url = 'https://www.instagram.com/shahid.ig_/';
    if (await canLaunchUrl(Uri.parse(url))) {
      await launchUrl(Uri.parse(url));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.rocket_launch, color: Colors.white),
            SizedBox(width: 12),
            Text(
              'Rocket Share',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ],
        ),
        backgroundColor: Colors.blue.shade600,
        elevation: 0,
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 8),
            child: IconButton(
              onPressed: _serverService.refreshNetwork,
              icon: const Icon(Icons.refresh, color: Colors.white),
              tooltip: 'Refresh Network',
              style: IconButton.styleFrom(
                backgroundColor: Colors.blue.shade700,
              ),
            ),
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.blue.shade600,
              Colors.blue.shade50,
            ],
            stops: const [0.0, 0.3],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 1,
              child: Container(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          child: NetworkStatusWidget(
                            networkStatus: _networkStatus,
                            currentIp: _currentIp,
                            networkName: _networkName,
                            qrData: _qrData,
                            onRefresh: _serverService.refreshNetwork,
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Developed by Shahid (M.Tech CSE IIITG) • ',
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.black87,
                            ),
                          ),
                          InkWell(
                            onTap: _instagram,
                            child: const Text(
                              'Instagram',
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.blue,
                                decoration: TextDecoration.underline,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 1,
              child: Container(
                margin: const EdgeInsets.fromLTRB(0, 24, 24, 24),
                child: TransferHistoryCard(
                  transfers: _transfers,
                  onDeleteFile: _serverService.deleteFile,
                  onOpenFile: (transfer) {
                    if (transfer.filePath != null) {
                      _serverService.openFileInExplorer(transfer.filePath!);
                    }
                  },
                  onClearAll: () {
                    setState(() {
                      _transfers.clear();
                    });
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}