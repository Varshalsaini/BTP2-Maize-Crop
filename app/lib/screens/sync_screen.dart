import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import '../globals.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  bool _isProcessing = false;
  String _statusMessage = "";
  
  // Global averaged matrix
  List<List<double>>? _receivedMatrix;
  // Labeled images from server
  List<Map<String, dynamic>> _receivedImages = [];

  // ---- SEND: Upload images + labels to server ----
  Future<void> _sendData() async {
    if (kIsWeb) {
      setState(() { _statusMessage = "Not supported on Web."; });
      return;
    }

    setState(() {
      _isProcessing = true;
      _statusMessage = "Uploading images...";
    });

    try {
      final directory = await getApplicationDocumentsDirectory();
      final imagesDir = Directory(p.join(directory.path, 'captured_images'));
      final jsonPath = p.join(imagesDir.path, 'col_data.json');
      final jsonFile = File(jsonPath);

      if (!await jsonFile.exists()) throw Exception("No data collected yet.");

      String content = await jsonFile.readAsString();
      if (content.isEmpty) throw Exception("No data collected yet.");

      List<dynamic> data = jsonDecode(content);
      if (data.isEmpty) throw Exception("No images found.");

      int uploaded = 0;
      int failed = 0;

      for (var item in data) {
        try {
          String imagePath = item['image_path'];
          File imageFile = File(imagePath);
          if (!await imageFile.exists()) { failed++; continue; }

          // Upload image with labels
          var uri = Uri.parse('${Globals.serverUrl}/upload_image');
          var request = http.MultipartRequest('POST', uri);
          request.fields['username'] = Globals.username;
          request.fields['caption'] = item['caption'] ?? "";
          request.fields['description'] = item['description'] ?? "";
          
          var bboxes = item['bboxes'];
          if (bboxes is List) {
            request.fields['bboxes'] = jsonEncode(bboxes);
          } else {
            String bboxStr = item['bbox'] ?? "";
            if (bboxStr.isNotEmpty) {
              request.fields['bboxes'] = jsonEncode([{"coords": bboxStr, "label": ""}]);
            } else {
              request.fields['bboxes'] = "[]";
            }
          }
          request.fields['latitude'] = (item['latitude'] ?? 0.0).toString();
          request.fields['longitude'] = (item['longitude'] ?? 0.0).toString();

          request.files.add(await http.MultipartFile.fromPath('image', imagePath));

          // Also send the matrix data (grayscale 64x64)
          final bytes = await imageFile.readAsBytes();
          final decodedImage = img.decodeImage(bytes);
          if (decodedImage != null) {
            const int size = 64;
            final resized = img.copyResize(decodedImage, width: size, height: size);
            List<List<double>> matrix = List.generate(size, (y) => 
              List.generate(size, (x) {
                final pixel = resized.getPixel(x, y);
                return pixel.r * 0.299 + pixel.g * 0.587 + pixel.b * 0.114;
              })
            );
            // Send matrix FIRST and wait for completion
            await http.post(
              Uri.parse('${Globals.serverUrl}/send_data'),
              headers: {"Content-Type": "application/json"},
              body: jsonEncode({"username": Globals.username, "matrix": matrix}),
            );
          }

          // THEN upload image (sequential, not parallel)
          var response = await request.send();
          if (response.statusCode == 200) { uploaded++; } else { failed++; }
        } catch (e) { failed++; }

        setState(() { _statusMessage = "Uploaded $uploaded / ${data.length}..."; });
      }

      setState(() { _statusMessage = "Done! Uploaded: $uploaded, Failed: $failed"; });
      
      // If all images were uploaded successfully, clear the local JSON so we don't send duplicates next time.
      if (uploaded > 0 && failed == 0) {
        await jsonFile.writeAsString("[]");
        setState(() { _statusMessage = "Done! Data synced & cleared locally."; });
      }

    } catch (e) {
      setState(() { _statusMessage = "Error: $e"; });
    } finally {
      setState(() { _isProcessing = false; });
    }
  }

  // ---- RECEIVE: Get averaged matrix + labeled images ----
  Future<void> _receiveData() async {
    setState(() {
      _isProcessing = true;
      _statusMessage = "Fetching data...";
    });

    try {
      // Fetch both in parallel
      final matrixFuture = http.get(Uri.parse('${Globals.serverUrl}/receive_data'));
      final imagesFuture = http.get(Uri.parse('${Globals.serverUrl}/get_images'));
      
      final responses = await Future.wait([matrixFuture, imagesFuture]);

      // Parse matrix
      if (responses[0].statusCode == 200) {
        final body = jsonDecode(responses[0].body);
        if (body['status'] == 'success') {
          List<dynamic> matrixDyn = body['matrix'];
          _receivedMatrix = matrixDyn.map((row) => 
            (row as List).map((e) => (e as num).toDouble()).toList()
          ).toList();
        }
      }

      // Parse images
      if (responses[1].statusCode == 200) {
        final body = jsonDecode(responses[1].body);
        if (body['status'] == 'success' && body['images'] != null) {
          _receivedImages = List<Map<String, dynamic>>.from(body['images']);
        }
      }

      setState(() {
        _statusMessage = "Matrix: ${_receivedMatrix != null ? '✅' : '❌'}  |  Images: ${_receivedImages.length}";
      });

    } catch (e) {
      setState(() { _statusMessage = "Error: $e"; });
    } finally {
      setState(() { _isProcessing = false; });
    }
  }

  // ---- RESET ----
  Future<void> _resetData() async {
    setState(() { _isProcessing = true; _statusMessage = "Clearing..."; });
    try {
      final response = await http.post(Uri.parse('${Globals.serverUrl}/clear_data'));
      if (response.statusCode == 200) {
        setState(() {
          _statusMessage = "All data cleared!";
          _receivedImages = [];
          _receivedMatrix = null;
        });
      }
    } catch (e) {
      setState(() { _statusMessage = "Error: $e"; });
    } finally {
      setState(() { _isProcessing = false; });
    }
  }

  // ---- EXPORT: Download training JSON ----
  Future<void> _exportDataset() async {
    setState(() { _isProcessing = true; _statusMessage = "Exporting dataset..."; });
    try {
      final response = await http.get(Uri.parse('${Globals.serverUrl}/export_dataset'));
      if (response.statusCode == 200) {
        final directory = await getApplicationDocumentsDirectory();
        final file = File(p.join(directory.path, 'maize_training_data.json'));
        await file.writeAsBytes(response.bodyBytes);
        
        setState(() {
          _statusMessage = "✅ Exported to: ${file.path}";
        });
        
        if (mounted) {
           showDialog(
             context: context,
             builder: (ctx) => AlertDialog(
               title: const Text("Dataset Exported"),
               content: Text("The training JSON has been saved to:\n\n${file.path}\n\nYou can use this file to train your YOLO model."),
               actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("OK"))],
             )
           );
        }
      } else {
        setState(() { _statusMessage = "Export failed (Server error)"; });
      }
    } catch (e) {
      setState(() { _statusMessage = "Export Error: $e"; });
    } finally {
      setState(() { _isProcessing = false; });
    }
  }

  // ---- EXPORT: Download full ZIP ----
  Future<void> _exportZip() async {
    setState(() { _isProcessing = true; _statusMessage = "Preparing ZIP bundle..."; });
    try {
      final response = await http.get(Uri.parse('${Globals.serverUrl}/export_zip'));
      if (response.statusCode == 200) {
        final directory = await getApplicationDocumentsDirectory();
        final file = File(p.join(directory.path, 'maize_full_dataset.zip'));
        await file.writeAsBytes(response.bodyBytes);
        
        setState(() {
          _statusMessage = "✅ ZIP Saved to: ${file.path}";
        });
        
        if (mounted) {
           showDialog(
             context: context,
             builder: (ctx) => AlertDialog(
               title: const Text("Full Dataset Exported"),
               content: Text("All images and labels have been bundled into a ZIP file at:\n\n${file.path}\n\nYou can use this bundle for training."),
               actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text("OK"))],
             )
           );
        }
      } else {
        setState(() { _statusMessage = "Export failed (Server error)"; });
      }
    } catch (e) {
      setState(() { _statusMessage = "Export Error: $e"; });
    } finally {
      setState(() { _isProcessing = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Sync Data")),
      body: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            // Buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _sendData,
                  icon: const Icon(Icons.cloud_upload),
                  label: const Text("Send"),
                ),
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _receiveData,
                  icon: const Icon(Icons.cloud_download),
                  label: const Text("Receive"),
                ),
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _exportDataset,
                  icon: const Icon(Icons.description),
                  label: const Text("Export JSON"),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.blue.shade100, foregroundColor: Colors.blue.shade900),
                ),
                ElevatedButton.icon(
                  onPressed: _isProcessing ? null : _exportZip,
                  icon: const Icon(Icons.archive),
                  label: const Text("Export ZIP"),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green.shade100, foregroundColor: Colors.green.shade900),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: _isProcessing ? null : _resetData,
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade100),
              child: const Text("Reset Server Data", style: TextStyle(color: Colors.red, fontSize: 12)),
            ),
            const SizedBox(height: 8),
            if (_isProcessing) const LinearProgressIndicator(),
            Text(_statusMessage, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.blue, fontSize: 13)),
            const SizedBox(height: 12),

            // Results
            Expanded(
              child: ListView(
                children: [
                  // ---- Global Averaged Matrix (Heatmap) ----
                  if (_receivedMatrix != null) ...[
                    const Text("Global Averaged Matrix (All Users)",
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 4),
                    const Text("Heatmap: Blue=Low, Green=Mid, Red=High",
                        style: TextStyle(fontSize: 11, color: Colors.grey)),
                    const SizedBox(height: 8),
                    Center(
                      child: Container(
                        width: 280,
                        height: 280,
                        decoration: BoxDecoration(border: Border.all(color: Colors.black)),
                        child: CustomPaint(
                          painter: _HeatmapPainter(_receivedMatrix!),
                        ),
                      ),
                    ),
                    const Divider(height: 30),
                  ],

                  // ---- Labeled Images ----
                  if (_receivedImages.isNotEmpty) ...[
                    Text("Labeled Images (${_receivedImages.length})",
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    const SizedBox(height: 8),
                    ..._receivedImages.map((imgData) => _ImageCard(
                      imageUrl: "${Globals.serverUrl}/uploads/${imgData['filename']}",
                      caption: imgData['caption'] ?? "",
                      description: imgData['description'] ?? "",
                      bboxes: List<Map<String, dynamic>>.from(imgData['bboxes'] ?? []),
                      username: imgData['username'] ?? "",
                      latitude: (imgData['latitude'] ?? 0.0).toDouble(),
                      longitude: (imgData['longitude'] ?? 0.0).toDouble(),
                    )),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Heatmap Painter (Blue -> Green -> Red) ----
class _HeatmapPainter extends CustomPainter {
  final List<List<double>> matrix;
  _HeatmapPainter(this.matrix);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final double cellW = size.width / matrix[0].length;
    final double cellH = size.height / matrix.length;

    for (int y = 0; y < matrix.length; y++) {
      for (int x = 0; x < matrix[0].length; x++) {
        int val = matrix[y][x].clamp(0, 255).toInt();
        int r = 0, g = 0, b = 0;
        if (val < 128) {
          double t = val / 128.0;
          b = ((1 - t) * 255).toInt();
          g = (t * 255).toInt();
        } else {
          double t = (val - 128) / 127.0;
          g = ((1 - t) * 255).toInt();
          r = (t * 255).toInt();
        }
        paint.color = Color.fromARGB(255, r, g, b);
        canvas.drawRect(Rect.fromLTWH(x * cellW, y * cellH, cellW, cellH), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

// ---- Image Card with Bounding Box Overlay ----
class _ImageCard extends StatelessWidget {
  final String imageUrl;
  final String caption;
  final String description;
  final List<Map<String, dynamic>> bboxes;
  final String username;
  final double latitude;
  final double longitude;

  const _ImageCard({
    required this.imageUrl,
    required this.caption,
    required this.description,
    required this.bboxes,
    required this.username,
    this.latitude = 0.0,
    this.longitude = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Image with bounding boxes
          LayoutBuilder(
            builder: (ctx, constraints) {
              return Stack(
                children: [
                  Image.network(
                    imageUrl,
                    width: constraints.maxWidth,
                    fit: BoxFit.fitWidth,
                    loadingBuilder: (ctx, child, progress) {
                      if (progress == null) return child;
                      return SizedBox(
                        height: 200,
                        child: Center(child: CircularProgressIndicator(
                          value: progress.expectedTotalBytes != null
                              ? progress.cumulativeBytesLoaded / progress.expectedTotalBytes!
                              : null,
                        )),
                      );
                    },
                    errorBuilder: (ctx, err, stack) => Container(
                      height: 200,
                      color: Colors.grey[300],
                      child: const Center(child: Icon(Icons.broken_image, size: 48)),
                    ),
                  ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _BBoxOverlayPainter(bboxes: bboxes),
                    ),
                  ),
                ],
              );
            },
          ),
          // Info
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (caption.isNotEmpty)
                  Text(caption, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                if (description.isNotEmpty)
                  Text(description, style: const TextStyle(color: Colors.grey, fontSize: 13)),
                const SizedBox(height: 4),
                Text("By: $username", style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                if (latitude != 0.0 || longitude != 0.0)
                  Text("📍 Location: ${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}", style: const TextStyle(fontSize: 11, color: Colors.red)),
                if (bboxes.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    children: bboxes.asMap().entries.map((entry) {
                      final i = entry.key;
                      final bbox = entry.value;
                      final label = bbox['label'] ?? "Box ${i + 1}";
                      final color = _boxColors[i % _boxColors.length];
                      return Chip(
                        label: Text(label.isNotEmpty ? label : "Box ${i + 1}",
                            style: const TextStyle(fontSize: 11)),
                        backgroundColor: color.withOpacity(0.2),
                        side: BorderSide(color: color),
                        visualDensity: VisualDensity.compact,
                      );
                    }).toList(),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

const _boxColors = [
  Colors.red, Colors.blue, Colors.green, Colors.orange,
  Colors.purple, Colors.teal, Colors.pink, Colors.amber,
];

class _BBoxOverlayPainter extends CustomPainter {
  final List<Map<String, dynamic>> bboxes;
  _BBoxOverlayPainter({required this.bboxes});

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < bboxes.length; i++) {
      final bbox = bboxes[i];
      final coords = bbox['coords'];
      if (coords == null || coords is! String || coords.isEmpty) continue;

      final parts = coords.split(',');
      if (parts.length != 4) continue;

      try {
        final x1 = double.parse(parts[0]) * size.width;
        final y1 = double.parse(parts[1]) * size.height;
        final x2 = double.parse(parts[2]) * size.width;
        final y2 = double.parse(parts[3]) * size.height;

        final color = _boxColors[i % _boxColors.length];
        final strokePaint = Paint()
          ..color = color ..strokeWidth = 2.5 ..style = PaintingStyle.stroke;
        final fillPaint = Paint()
          ..color = color.withOpacity(0.15) ..style = PaintingStyle.fill;

        final rect = Rect.fromLTRB(x1, y1, x2, y2);
        canvas.drawRect(rect, fillPaint);
        canvas.drawRect(rect, strokePaint);

        final label = (bbox['label'] ?? "").toString();
        if (label.isNotEmpty) {
          final tp = TextPainter(
            text: TextSpan(
              text: " $label ",
              style: TextStyle(color: Colors.white, fontSize: 11, backgroundColor: color),
            ),
            textDirection: TextDirection.ltr,
          );
          tp.layout();
          final labelY = y1 > tp.height ? y1 - tp.height : y1;
          tp.paint(canvas, Offset(x1, labelY));
        }
      } catch (_) {}
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
