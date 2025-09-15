import 'package:flutter/material.dart';
import '../services/server_service.dart';

class TransferItemWidget extends StatelessWidget {
  final FileTransfer transfer;
  final Function(FileTransfer) onDelete;
  final Function(FileTransfer) onOpen;

  const TransferItemWidget({
    super.key,
    required this.transfer,
    required this.onDelete,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          _buildStatusIcon(),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  transfer.filename,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  transfer.error ??
                      (transfer.completed ? 'Completed' : 'Transferring...'),
                  style: TextStyle(
                    fontSize: 14,
                    color: transfer.error != null
                        ? Colors.red.shade600
                        : (transfer.completed
                            ? Colors.green.shade600
                            : Colors.blue.shade600),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatDateTime(transfer.timestamp),
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ),
          if (transfer.completed && transfer.filePath != null) ...[
            IconButton(
              onPressed: () => onOpen(transfer),
              icon: const Icon(Icons.folder_open_outlined),
              tooltip: 'Open in Explorer',
              style: IconButton.styleFrom(
                backgroundColor: Colors.blue.shade50,
                foregroundColor: Colors.blue.shade600,
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: () => _showDeleteDialog(context, transfer),
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete File',
              style: IconButton.styleFrom(
                backgroundColor: Colors.red.shade50,
                foregroundColor: Colors.red.shade600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusIcon() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: transfer.error != null
            ? Colors.red.shade100
            : (transfer.completed
                ? Colors.green.shade100
                : Colors.blue.shade100),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        transfer.error != null
            ? Icons.error_outline
            : (transfer.completed
                ? Icons.check_circle_outline
                : Icons.download_outlined),
        color: transfer.error != null
            ? Colors.red.shade600
            : (transfer.completed
                ? Colors.green.shade600
                : Colors.blue.shade600),
        size: 24,
      ),
    );
  }

  String _formatDateTime(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inDays > 0) {
      return '${difference.inDays} day${difference.inDays == 1 ? '' : 's'} ago';
    } else if (difference.inHours > 0) {
      return '${difference.inHours} hour${difference.inHours == 1 ? '' : 's'} ago';
    } else if (difference.inMinutes > 0) {
      return '${difference.inMinutes} minute${difference.inMinutes == 1 ? '' : 's'} ago';
    } else {
      return 'Just now';
    }
  }

  void _showDeleteDialog(BuildContext context, FileTransfer transfer) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete File'),
        content: Text(
          'Are you sure you want to permanently delete "${transfer.filename}"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              onDelete(transfer);
              Navigator.pop(context);
            },
            style: TextButton.styleFrom(
              foregroundColor: Colors.red,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}