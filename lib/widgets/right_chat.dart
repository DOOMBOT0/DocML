import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

class RightChat extends StatefulWidget {
  const RightChat({super.key});

  @override
  State<RightChat> createState() => _RightChatState();
}

class _RightChatState extends State<RightChat> {
  final List<Map<String, dynamic>> _messages = [
    {
      'sender': 'AI',
      'message': 'Hello! Upload a document or ask me a question.',
      'sources': [],
    },
  ];
  final TextEditingController _controller = TextEditingController();
  bool _isLoading = false;
  final String _apiUrl = 'http://localhost:8000';

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      // ← Enable text selection
      child: Container(
        width: 350,
        color: const Color.fromARGB(255, 241, 233, 253),
        child: Column(
          children: [
            // Header with Upload Button
            Container(
              padding: const EdgeInsets.all(16),
              color: const Color.fromARGB(255, 241, 233, 253),
              child: Row(
                children: [
                  const CircleAvatar(
                    backgroundColor: Colors.blue,
                    child: Icon(Icons.chat, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Doc Assistant',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  // Upload Button
                  IconButton(
                    icon: const Icon(Icons.upload_file, size: 24),
                    onPressed: _isLoading ? null : _pickAndUploadFile,
                    tooltip: 'Upload Document (PDF, DOCX, TXT, HTML)',
                    color: Colors.blue[700],
                  ),
                ],
              ),
            ),

            // Messages
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _messages.length + (_isLoading ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_isLoading && index == _messages.length) {
                    return _buildLoadingIndicator();
                  }
                  final message = _messages[index];
                  return _buildMessageBubble(message);
                },
              ),
            ),

            // Input
            Container(
              padding: const EdgeInsets.all(16),
              color: const Color.fromARGB(255, 241, 233, 253),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      enabled: !_isLoading,
                      decoration: const InputDecoration(
                        hintText: 'Ask about your documents...',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.all(Radius.circular(24)),
                        ),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: _sendMessage,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: _isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                    onPressed: _isLoading
                        ? null
                        : () => _sendMessage(_controller.text),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(Map<String, dynamic> message) {
    final isAI = message['sender'] == 'AI';
    return Align(
      alignment: isAI ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(maxWidth: 240),
        decoration: BoxDecoration(
          color: isAI ? Colors.blue[100] : Colors.green[100],
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isAI)
              SelectableText(
                // ← Selectable for AI messages
                message['message'],
                style: const TextStyle(fontSize: 14),
              )
            else
              Text(message['message'], style: const TextStyle(fontSize: 14)),

            if (isAI &&
                message['sources'] != null &&
                message['sources'].isNotEmpty) ...[
              const SizedBox(height: 8),
              const Divider(height: 16),
              const Text(
                '📚 Sources:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
              ...message['sources'].map<Widget>(
                (source) => Padding(
                  padding: const EdgeInsets.only(left: 8, top: 2),
                  child: SelectableText(
                    '• $source',
                    style: TextStyle(fontSize: 11, color: Colors.grey[700]),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingIndicator() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.blue[100],
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            const Text('Processing...', style: TextStyle(fontSize: 14)),
          ],
        ),
      ),
    );
  }

  // 📁 FILE UPLOAD FUNCTION
  Future<void> _pickAndUploadFile() async {
    try {
      // Open file picker
      FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'docx', 'txt', 'html', 'md'],
      );

      if (result != null && result.files.single.path != null) {
        final File file = File(result.files.single.path!);
        final String fileName = result.files.single.name;

        // Show uploading message
        setState(() {
          _messages.add({
            'sender': 'User',
            'message': '📎 Uploading: $fileName',
            'sources': [],
          });
          _isLoading = true;
        });

        // Create multipart request
        var request = http.MultipartRequest(
          'POST',
          Uri.parse('$_apiUrl/ingest-file'),
        );

        // Add file
        request.files.add(
          await http.MultipartFile.fromPath(
            'file',
            file.path,
            filename: fileName,
          ),
        );

        // Add metadata
        request.fields['title'] = fileName;
        request.fields['doc_id'] = DateTime.now().millisecondsSinceEpoch
            .toString();

        // Send request
        var response = await request.send();

        if (response.statusCode == 200) {
          final responseData = await response.stream.bytesToString();
          final data = jsonDecode(responseData);

          setState(() {
            _messages.add({
              'sender': 'AI',
              'message':
                  '✅ Successfully ingested "$fileName"!\n\n📊 Chunks created: ${data['chunks_ingested']}\n\nYou can now ask questions about this document.',
              'sources': [fileName],
            });
          });
        } else {
          final errorBody = await response.stream.bytesToString();
          _addError('Upload failed: ${response.statusCode}\n$errorBody');
        }
      }
    } catch (e) {
      _addError('File pick error: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _sendMessage(String text) async {
    if (text.isEmpty || _isLoading) return;

    setState(() {
      _messages.add({'sender': 'User', 'message': text});
      _isLoading = true;
    });
    _controller.clear();

    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/chat'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'query': text, 'session_id': 'default'}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() {
          _messages.add({
            'sender': 'AI',
            'message': data['answer'],
            'sources': data['sources'] ?? [],
          });
        });
      } else {
        _addError('Error: ${response.statusCode}');
      }
    } catch (e) {
      _addError(
        'Connection failed: $e\nMake sure Python server is running on port 8000',
      );
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _addError(String error) {
    setState(() {
      _messages.add({'sender': 'AI', 'message': '❌ $error', 'sources': []});
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
