import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:http/http.dart' as http;
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import '../globals.dart';

// A labeled bounding box
class LabeledBox {
  Rect rect;
  String label;
  LabeledBox({required this.rect, this.label = ""});
}

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key});

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  XFile? _image;
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _captionController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  bool _isSaving = false;
  bool _isDetecting = false;
  bool _isConsulting = false;

  double _currentLat = 0.0;
  double _currentLng = 0.0;

  Future<void> _fetchLocation() async {
    final status = await Permission.location.request();
    if (status.isGranted) {
      try {
        Position position = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 10),
        );
        setState(() {
          _currentLat = position.latitude;
          _currentLng = position.longitude;
        });
        if (mounted) {
           ScaffoldMessenger.of(context).showSnackBar(
             const SnackBar(content: Text("📍 Location Captured!"), duration: Duration(seconds: 1))
           );
        }
      } catch (e) {
        debugPrint("Location error: $e");
        if (mounted) {
           ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text("Location Error: $e"))
           );
        }
      }
    } else {
      if (mounted) {
         ScaffoldMessenger.of(context).showSnackBar(
           const SnackBar(content: Text("Location permission denied."))
         );
      }
    }
  }

  // Bounding boxes
  List<LabeledBox> _boxes = [];
  List<List<LabeledBox>> _history = [];
  int _historyIndex = -1;

  void _saveHistory() {
    if (_historyIndex < _history.length - 1) {
      _history.removeRange(_historyIndex + 1, _history.length);
    }
    final copy = _boxes.map((b) => LabeledBox(rect: b.rect, label: b.label)).toList();
    _history.add(copy);
    _historyIndex++;
  }

  void _undo() {
    if (_historyIndex > 0) {
      _historyIndex--;
      setState(() {
        _boxes = _history[_historyIndex].map((b) => LabeledBox(rect: b.rect, label: b.label)).toList();
        _selectedBoxIndex = null;
      });
    }
  }

  void _redo() {
    if (_historyIndex < _history.length - 1) {
      _historyIndex++;
      setState(() {
        _boxes = _history[_historyIndex].map((b) => LabeledBox(rect: b.rect, label: b.label)).toList();
        _selectedBoxIndex = null;
      });
    }
  }

  void _increaseBoxSize() {
    if (_selectedBoxIndex == null) return;
    setState(() {
      final box = _boxes[_selectedBoxIndex!];
      box.rect = Rect.fromCenter(
        center: box.rect.center,
        width: box.rect.width + 20,
        height: box.rect.height + 20,
      );
    });
    _saveHistory();
  }

  void _decreaseBoxSize() {
    if (_selectedBoxIndex == null) return;
    setState(() {
      final box = _boxes[_selectedBoxIndex!];
      double newW = box.rect.width - 20;
      double newH = box.rect.height - 20;
      if (newW < 20) newW = 20;
      if (newH < 20) newH = 20;
      box.rect = Rect.fromCenter(
        center: box.rect.center,
        width: newW,
        height: newH,
      );
    });
    _saveHistory();
  }

  void _deleteBox() {
    if (_selectedBoxIndex == null) return;
    setState(() {
      _boxes.removeAt(_selectedBoxIndex!);
      _selectedBoxIndex = null;
    });
    _saveHistory();
  }

  Offset? _startPoint;
  Offset? _currentPoint;
  final GlobalKey _imageKey = GlobalKey();

  // Mode: 'select' to move/resize, 'pan' to move view
  String _mode = 'select';
  int? _selectedBoxIndex;
  String? _dragHandle; // 'tl','tr','bl','br','move'

  // Zoom
  final TransformationController _transformCtrl = TransformationController();

  Future<void> _getImage(ImageSource source) async {
    final XFile? photo = await _picker.pickImage(source: source);
    if (photo != null) {
      _fetchLocation();
      setState(() {
        _image = photo;
        _boxes = [];
        _history = [];
        _historyIndex = -1;
        _startPoint = null;
        _currentPoint = null;
        _selectedBoxIndex = null;
        _transformCtrl.value = Matrix4.identity();
      });
      _saveHistory();
    }
  }

  Size _imageWidgetSize() {
    final RenderBox renderBox =
        _imageKey.currentContext!.findRenderObject() as RenderBox;
    return renderBox.size;
  }

  void _addDefaultBox() {
    Size sz = const Size(300, 300);
    try {
      sz = _imageWidgetSize();
    } catch (_) {}
    
    final center = Offset(sz.width / 2, sz.height / 2);
    final box = LabeledBox(rect: Rect.fromCenter(center: center, width: 100, height: 100));
    setState(() {
      _boxes.add(box);
      _mode = 'select';
      _selectedBoxIndex = _boxes.length - 1;
    });
    _saveHistory();
    _showLabelDialog(_boxes.length - 1);
  }

  // --- Select/Resize mode handlers ---
  void _onSelectStart(DragStartDetails d) {
    final pos = d.localPosition;
    // Check if touching a handle of selected box
    if (_selectedBoxIndex != null) {
      final handle = _hitTestHandle(_boxes[_selectedBoxIndex!].rect, pos);
      if (handle != null) {
        _dragHandle = handle;
        return;
      }
    }
    // Check if touching any box
    for (int i = _boxes.length - 1; i >= 0; i--) {
      if (_boxes[i].rect.contains(pos)) {
        setState(() {
          _selectedBoxIndex = i;
          _dragHandle = 'move';
        });
        return;
      }
    }
    // Check handles of any box
    for (int i = _boxes.length - 1; i >= 0; i--) {
      final handle = _hitTestHandle(_boxes[i].rect, pos);
      if (handle != null) {
        setState(() {
          _selectedBoxIndex = i;
          _dragHandle = handle;
        });
        return;
      }
    }
    setState(() {
      _selectedBoxIndex = null;
      _dragHandle = null;
    });
  }

  void _onSelectUpdate(DragUpdateDetails d) {
    if (_selectedBoxIndex == null || _dragHandle == null) return;
    final delta = d.delta;
    final box = _boxes[_selectedBoxIndex!];
    setState(() {
      switch (_dragHandle) {
        case 'move':
          box.rect = box.rect.shift(delta);
          break;
        case 'tl':
          box.rect = Rect.fromPoints(
            Offset(box.rect.left + delta.dx, box.rect.top + delta.dy),
            box.rect.bottomRight,
          );
          break;
        case 'tr':
          box.rect = Rect.fromPoints(
            box.rect.bottomLeft,
            Offset(box.rect.right + delta.dx, box.rect.top + delta.dy),
          );
          break;
        case 'bl':
          box.rect = Rect.fromPoints(
            box.rect.topRight,
            Offset(box.rect.left + delta.dx, box.rect.bottom + delta.dy),
          );
          break;
        case 'br':
          box.rect = Rect.fromPoints(
            box.rect.topLeft,
            Offset(box.rect.right + delta.dx, box.rect.bottom + delta.dy),
          );
          break;
      }
    });
  }

  void _onSelectEnd(DragEndDetails d) {
    if (_dragHandle != null) _saveHistory();
    _dragHandle = null;
  }

  String? _hitTestHandle(Rect rect, Offset pos) {
    double r = (rect.width < 60 || rect.height < 60) ? 10 : 30; // Shrink radius for small boxes so they don't overlap!
    if ((pos - rect.topLeft).distance < r) return 'tl';
    if ((pos - rect.topRight).distance < r) return 'tr';
    if ((pos - rect.bottomLeft).distance < r) return 'bl';
    if ((pos - rect.bottomRight).distance < r) return 'br';
    return null;
  }

  // --- Label dialog ---
  Future<void> _showLabelDialog(int index) async {
    final ctrl = TextEditingController(text: _boxes[index].label);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Label for Box ${index + 1}"),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(hintText: "e.g. Diseased leaf, Healthy, etc."),
          autofocus: true,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, null), child: const Text("Skip")),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text("Save")),
        ],
      ),
    );
    if (result != null) {
      setState(() {
        _boxes[index].label = result;
      });
      _saveHistory();
    }
  }

  // --- Save ---
  List<Map<String, dynamic>> _getBoxesData() {
    if (_boxes.isEmpty || _imageKey.currentContext == null) return [];
    final sz = _imageWidgetSize();
    return _boxes.map((b) {
      double x1 = (b.rect.left / sz.width).clamp(0.0, 1.0);
      double y1 = (b.rect.top / sz.height).clamp(0.0, 1.0);
      double x2 = (b.rect.right / sz.width).clamp(0.0, 1.0);
      double y2 = (b.rect.bottom / sz.height).clamp(0.0, 1.0);
      return {
        "coords": "${x1.toStringAsFixed(3)},${y1.toStringAsFixed(3)},${x2.toStringAsFixed(3)},${y2.toStringAsFixed(3)}",
        "label": b.label,
      };
    }).toList();
  }

  Future<void> _saveData() async {
    if (_image == null) return;

    if (kIsWeb) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saving locally is not supported on Web.')),
        );
      }
      return;
    }

    setState(() { _isSaving = true; });

    try {
      final directory = await getApplicationDocumentsDirectory();
      final imagesDir = Directory(p.join(directory.path, 'captured_images'));
      if (!await imagesDir.exists()) {
        await imagesDir.create(recursive: true);
      }

      final String timestamp = DateTime.now().millisecondsSinceEpoch.toString();
      final String fileName = 'maize_$timestamp.jpg';
      final String savedImagePath = p.join(imagesDir.path, fileName);
      await _image!.saveTo(savedImagePath);

      final boxesData = _getBoxesData();

      final Map<String, dynamic> metadata = {
        'image_path': savedImagePath,
        'caption': _captionController.text,
        'description': _descController.text,
        'bboxes': boxesData,
        'bbox': boxesData.isNotEmpty ? boxesData.first['coords'] : "",
        'latitude': _currentLat,
        'longitude': _currentLng,
        'timestamp': timestamp,
      };

      final String jsonPath = p.join(imagesDir.path, 'col_data.json');
      File jsonFile = File(jsonPath);
      List<dynamic> currentData = [];
      if (await jsonFile.exists()) {
        String content = await jsonFile.readAsString();
        if (content.isNotEmpty) currentData = jsonDecode(content);
      }
      currentData.add(metadata);
      await jsonFile.writeAsString(jsonEncode(currentData));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved with ${_boxes.length} labeled box(es)!')),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
      }
    } finally {
      if (mounted) setState(() { _isSaving = false; });
    }
  }

  Future<void> _autoDetect() async {
    if (_image == null) return;
    setState(() { _isDetecting = true; });

    try {
      var request = http.MultipartRequest('POST', Uri.parse('${Globals.serverUrl}/auto_detect'));
      request.files.add(await http.MultipartFile.fromPath('image', _image!.path));
      
      final response = await request.send();
      final respStr = await response.stream.bytesToString();
      
      if (response.statusCode == 200) {
        final data = jsonDecode(respStr);
        if (data['status'] == 'success') {
          final List boxesList = data['predictions'] ?? [];
          final double imgW = (data['width'] ?? 1.0).toDouble();
          final double imgH = (data['height'] ?? 1.0).toDouble();
          
          if (!mounted) return;
          final sz = _imageWidgetSize();
          
          double widgetAspect = sz.width / sz.height;
          double imageAspect = imgW / imgH;
          double drawW, drawH, drawX, drawY;
          
          if (widgetAspect > imageAspect) {
             drawH = sz.height;
             drawW = sz.height * imageAspect;
             drawX = (sz.width - drawW) / 2;
             drawY = 0;
          } else {
             drawW = sz.width;
             drawH = sz.width / imageAspect;
             drawX = 0;
             drawY = (sz.height - drawH) / 2;
          }
          
          List<LabeledBox> newBoxes = [];
          for (var item in boxesList) {
             double nx = item['x'] / imgW;
             double ny = item['y'] / imgH;
             double nw = item['width'] / imgW;
             double nh = item['height'] / imgH;
             
             double cx = drawX + (nx * drawW);
             double cy = drawY + (ny * drawH);
             double w = nw * drawW;
             double h = nh * drawH;
             
             double confidence = item['confidence'] ?? 0.0;
             String label = "${item['class']} ${(confidence * 100).toStringAsFixed(0)}%";
             
             newBoxes.add(LabeledBox(
               rect: Rect.fromCenter(center: Offset(cx, cy), width: w, height: h), 
               label: label
             ));
          }
          
          setState(() {
            _boxes.addAll(newBoxes);
          });
          
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Auto-detected ${newBoxes.length} objects!')),
          );
        } else {
          throw Exception(data['message']);
        }
      } else {
        throw Exception("Server Error ${response.statusCode}");
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Detection Error: $e')));
      }
    } finally {
      if (mounted) setState(() { _isDetecting = false; });
    }
  }

  Future<void> _consultAI() async {
    if (_image == null) return;
    setState(() { _isConsulting = true; });

    try {
      var request = http.MultipartRequest('POST', Uri.parse('${Globals.serverUrl}/recommend_treatment'));
      request.files.add(await http.MultipartFile.fromPath('image', _image!.path));
      
      // We send the first box label if available, else generic 'disease'
      String label = _boxes.isNotEmpty ? _boxes.first.label : "disease";
      request.fields['detection_label'] = label;
      
      final response = await request.send();
      final respStr = await response.stream.bytesToString();
      
      if (response.statusCode == 200) {
        final data = jsonDecode(respStr);
        if (data['status'] == 'success') {
          final String recommendation = data['recommendation'];
          if (!mounted) return;
          
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            builder: (ctx) => Container(
              height: MediaQuery.of(context).size.height * 0.7,
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const Text("AI Treatment Recommendation", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const Divider(),
                  Expanded(
                    child: Markdown(data: recommendation),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text("Close"),
                  )
                ],
              ),
            ),
          );
        } else {
          throw Exception(data['message']);
        }
      } else {
        throw Exception("Server Error ${response.statusCode}");
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Consultation Error: $e')));
      }
    } finally {
      if (mounted) setState(() { _isConsulting = false; });
    }
  }

  @override
  void dispose() {
    _transformCtrl.dispose();
    _captionController.dispose();
    _descController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Capture & Label")),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            // Image area
            _image == null
                ? Container(
                    height: 300,
                    color: Colors.grey[300],
                    child: const Center(child: Text("No Image Captured")),
                  )
                : Column(
                    children: [
                      // Mode toggle
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        children: [
                          ActionChip(
                            label: const Text("➕ Add Box"),
                            onPressed: _addDefaultBox,
                          ),
                          ChoiceChip(
                            label: const Text("👆 Edit Boxes"),
                            selected: _mode == 'select',
                            onSelected: (_) => setState(() { _mode = 'select'; }),
                          ),
                          ChoiceChip(
                            label: const Text("✋ Pan"),
                            selected: _mode == 'pan',
                            onSelected: (_) => setState(() { _mode = 'pan'; _selectedBoxIndex = null; }),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _mode == 'select' 
                            ? "Drag center to move box. Drag corners to resize." 
                            : "Drag anywhere to move the zoomed picture.",
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),

                      // Zoomable image with bounding boxes
                      SizedBox(
                        height: 400,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: InteractiveViewer(
                                transformationController: _transformCtrl,
                                minScale: 1.0,
                                maxScale: 5.0,
                                panEnabled: _mode == 'pan',
                                scaleEnabled: false,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onPanStart: _mode == 'select' ? _onSelectStart : null,
                                  onPanUpdate: _mode == 'select' ? _onSelectUpdate : null,
                                  onPanEnd: _mode == 'select' ? _onSelectEnd : null,
                                  child: Stack(
                                    children: [
                                      kIsWeb
                                          ? Image.network(_image!.path,
                                              key: _imageKey, width: double.infinity, fit: BoxFit.contain)
                                          : Image.file(File(_image!.path),
                                              key: _imageKey, width: double.infinity, fit: BoxFit.contain),
                                      Positioned.fill(
                                        child: CustomPaint(
                                          painter: MultiBoundingBoxPainter(
                                            boxes: _boxes,
                                            startPoint: _startPoint,
                                            currentPoint: _currentPoint,
                                            selectedIndex: _selectedBoxIndex,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: 12,
                              right: 12,
                              child: Column(
                                children: [
                                  FloatingActionButton(
                                    mini: true,
                                    heroTag: "zoomInBtn",
                                    onPressed: () {
                                      _transformCtrl.value = _transformCtrl.value.clone()..scale(1.25);
                                    },
                                    child: const Icon(Icons.zoom_in),
                                  ),
                                  const SizedBox(height: 8),
                                  FloatingActionButton(
                                    mini: true,
                                    heroTag: "zoomOutBtn",
                                    onPressed: () {
                                      _transformCtrl.value = _transformCtrl.value.clone()..scale(0.8);
                                    },
                                    child: const Icon(Icons.zoom_out),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Box controls
                      if (_boxes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 4,
                            children: [
                              Text("${_boxes.length} box(es)",
                                  style: const TextStyle(color: Colors.green, fontSize: 12)),
                              TextButton(
                                onPressed: _historyIndex > 0 ? _undo : null,
                                child: Text("Undo", style: TextStyle(fontSize: 12, color: _historyIndex > 0 ? Colors.orange : Colors.grey)),
                              ),
                              TextButton(
                                onPressed: _historyIndex < _history.length - 1 ? _redo : null,
                                child: Text("Redo", style: TextStyle(fontSize: 12, color: _historyIndex < _history.length - 1 ? Colors.blue : Colors.grey)),
                              ),
                              TextButton(
                                onPressed: _boxes.isNotEmpty ? () {
                                  setState(() { _boxes.clear(); _selectedBoxIndex = null; });
                                  _saveHistory();
                                } : null,
                                child: Text("Clear All", style: TextStyle(fontSize: 12, color: _boxes.isNotEmpty ? Colors.red : Colors.grey)),
                              ),
                                if (_selectedBoxIndex != null)
                                  TextButton(
                                    onPressed: _deleteBox,
                                    child: const Text("Delete Box", style: TextStyle(fontSize: 12, color: Colors.red)),
                                  ),
                                if (_selectedBoxIndex != null)
                                  TextButton(
                                    onPressed: () => _showLabelDialog(_selectedBoxIndex!),
                                    child: const Text("Edit Label", style: TextStyle(fontSize: 12)),
                                  ),
                              if (_selectedBoxIndex != null)
                                TextButton(
                                  onPressed: _increaseBoxSize,
                                  child: const Text("+ Size", style: TextStyle(fontSize: 12, color: Colors.blue)),
                                ),
                              if (_selectedBoxIndex != null)
                                TextButton(
                                  onPressed: _decreaseBoxSize,
                                  child: const Text("- Size", style: TextStyle(fontSize: 12, color: Colors.blue)),
                                ),
                            ],
                          ),
                        ),

                      // Box list
                      if (_boxes.isNotEmpty)
                        SizedBox(
                          height: 50,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            itemCount: _boxes.length,
                            itemBuilder: (ctx, i) {
                              final color = _boxColors[i % _boxColors.length];
                              final isSelected = i == _selectedBoxIndex;
                              return GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _mode = 'select';
                                    _selectedBoxIndex = i;
                                  });
                                },
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 4),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: isSelected ? color.withOpacity(0.3) : Colors.grey[200],
                                    border: Border.all(color: color, width: isSelected ? 2 : 1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text("Box ${i + 1}", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color)),
                                      if (_boxes[i].label.isNotEmpty)
                                        Text(_boxes[i].label, style: const TextStyle(fontSize: 10), overflow: TextOverflow.ellipsis),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),

            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: () => _getImage(ImageSource.camera),
                  icon: const Icon(Icons.camera),
                  label: const Text("Take Photo"),
                ),
                ElevatedButton.icon(
                  onPressed: () => _getImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library),
                  label: const Text("Gallery"),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _fetchLocation,
              icon: const Icon(Icons.location_on),
              label: Text(_currentLat == 0.0 ? "Get Location 📍" : "Update Location 📍"),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.orange.shade100, foregroundColor: Colors.orange.shade900),
            ),
            if (_currentLat != 0.0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text("📍 Lat: ${_currentLat.toStringAsFixed(5)}, Lng: ${_currentLng.toStringAsFixed(5)}", 
                  style: const TextStyle(fontSize: 12, color: Colors.red, fontWeight: FontWeight.bold)),
              ),

            const SizedBox(height: 16),
            if (_image != null)
              _isDetecting
                  ? const CircularProgressIndicator()
                  : ElevatedButton.icon(
                      onPressed: _autoDetect,
                      icon: const Icon(Icons.auto_awesome),
                      label: const Text("Auto Detect 🤖"),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.blue, foregroundColor: Colors.white),
                    ),
            
            const SizedBox(height: 8),
            if (_image != null)
              _isConsulting
                  ? const CircularProgressIndicator()
                  : ElevatedButton.icon(
                      onPressed: _consultAI,
                      icon: const Icon(Icons.psychology),
                      label: const Text("Consult AI Agent 🧠"),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.purple, foregroundColor: Colors.white),
                    ),

            const SizedBox(height: 16),
            const Text("Labels (Optional)", style: TextStyle(fontWeight: FontWeight.bold)),
            TextField(
              controller: _captionController,
              decoration: const InputDecoration(labelText: "Caption"),
            ),
            TextField(
              controller: _descController,
              decoration: const InputDecoration(labelText: "Description"),
            ),

            const SizedBox(height: 16),
            _isSaving
                ? const CircularProgressIndicator()
                : ElevatedButton(
                    onPressed: _image != null ? _saveData : null,
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green, foregroundColor: Colors.white),
                    child: const Text("Save Data"),
                  ),
          ],
        ),
      ),
    );
  }
}

// Colors for boxes
const _boxColors = [
  Colors.red, Colors.blue, Colors.green, Colors.orange,
  Colors.purple, Colors.teal, Colors.pink, Colors.amber,
];

class MultiBoundingBoxPainter extends CustomPainter {
  final List<LabeledBox> boxes;
  final Offset? startPoint;
  final Offset? currentPoint;
  final int? selectedIndex;

  MultiBoundingBoxPainter({
    required this.boxes,
    this.startPoint,
    this.currentPoint,
    this.selectedIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (int i = 0; i < boxes.length; i++) {
      final color = _boxColors[i % _boxColors.length];
      final isSelected = i == selectedIndex;
      final strokePaint = Paint()
        ..color = color
        ..strokeWidth = isSelected ? 3.0 : 2.0
        ..style = PaintingStyle.stroke;
      final fillPaint = Paint()
        ..color = color.withOpacity(isSelected ? 0.2 : 0.1)
        ..style = PaintingStyle.fill;

      canvas.drawRect(boxes[i].rect, fillPaint);
      canvas.drawRect(boxes[i].rect, strokePaint);

      // Label tag
      final label = boxes[i].label.isNotEmpty ? boxes[i].label : "Box ${i + 1}";
      final tp = TextPainter(
        text: TextSpan(
          text: " $label ",
          style: TextStyle(color: Colors.white, fontSize: 11, backgroundColor: color),
        ),
        textDirection: TextDirection.ltr,
      );
      tp.layout();
      tp.paint(canvas, Offset(boxes[i].rect.left, boxes[i].rect.top - tp.height));

      // Resize handles for selected box
      if (isSelected) {
        final handlePaint = Paint()
          ..color = color
          ..style = PaintingStyle.fill;
        final handleBorder = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        const double r = 7;
        for (final corner in [
          boxes[i].rect.topLeft,
          boxes[i].rect.topRight,
          boxes[i].rect.bottomLeft,
          boxes[i].rect.bottomRight,
        ]) {
          canvas.drawCircle(corner, r, handlePaint);
          canvas.drawCircle(corner, r, handleBorder);
        }
      }
    }

    // In-progress drawing
    if (startPoint != null && currentPoint != null) {
      final nextColor = _boxColors[boxes.length % _boxColors.length];
      final dragStroke = Paint()
        ..color = nextColor
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      final dragFill = Paint()
        ..color = nextColor.withOpacity(0.1)
        ..style = PaintingStyle.fill;
      final rect = Rect.fromPoints(startPoint!, currentPoint!);
      canvas.drawRect(rect, dragFill);
      canvas.drawRect(rect, dragStroke);
    }
  }

  @override
  bool shouldRepaint(covariant MultiBoundingBoxPainter old) => true;
}
