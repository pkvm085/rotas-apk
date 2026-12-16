import 'dart:math' as math;
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(const RouteOptimizerApp());

class RouteOptimizerApp extends StatelessWidget {
  const RouteOptimizerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Otimizador de Rotas',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFEE4D2D)),
        useMaterial3: true,
      ),
      home: const RouteHomePage(),
    );
  }
}

class DeliveryPackage {
  final String code;
  final String address;
  final String neighborhood;
  final String city;
  final double lat;
  final double lon;
  final int? originalSequence;
  final String? sourceStop;

  const DeliveryPackage({
    required this.code,
    required this.address,
    required this.neighborhood,
    required this.city,
    required this.lat,
    required this.lon,
    this.originalSequence,
    this.sourceStop,
  });
}

class DeliveryStop {
  final String key;
  final String address;
  final String neighborhood;
  final String city;
  final LatLng point;
  final List<DeliveryPackage> packages;

  const DeliveryStop({
    required this.key,
    required this.address,
    required this.neighborhood,
    required this.city,
    required this.point,
    required this.packages,
  });
}

class RouteHomePage extends StatefulWidget {
  const RouteHomePage({super.key});

  @override
  State<RouteHomePage> createState() => _RouteHomePageState();
}

class _RouteHomePageState extends State<RouteHomePage> {
  static const _orange = Color(0xFFEE4D2D);
  final MapController _mapController = MapController();

  final List<String> _vehicleTypes = const [
    'PASSEIO', 'MOTO', 'VAN', 'FIORINO', 'UTILITÁRIO', 'INDEPENDENTE'
  ];

  String _vehicle = 'PASSEIO';
  List<DeliveryPackage> _packages = [];
  List<DeliveryStop> _stops = [];
  List<DeliveryStop> _optimized = [];
  LatLng? _origin;
  bool _loading = false;
  String _status = 'Importe a planilha XLSX para começar.';
  String? _fileName;
  int _ignoredRows = 0;
  double? _estimatedKm;

  Future<void> _pickSpreadsheet() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        withData: true,
      );
      if (result == null || result.files.single.bytes == null) return;
      setState(() {
        _loading = true;
        _status = 'Lendo planilha...';
        _fileName = result.files.single.name;
      });
      final parsed = _parseWorkbook(result.files.single.bytes!);
      final grouped = _groupStops(parsed.$1);
      setState(() {
        _packages = parsed.$1;
        _stops = grouped;
        _optimized = [];
        _ignoredRows = parsed.$2;
        _loading = false;
        _status = '${_packages.length} pacotes em ${_stops.length} paradas identificadas.';
      });
      if (_stops.isNotEmpty) {
        final first = _stops.first.point;
        _mapController.move(first, 12);
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _status = 'Não foi possível ler o arquivo: $e';
      });
    }
  }

  (List<DeliveryPackage>, int) _parseWorkbook(Uint8List bytes) {
    final book = Excel.decodeBytes(bytes);
    if (book.tables.isEmpty) throw Exception('A planilha não possui abas.');
    final sheet = book.tables.values.first;
    if (sheet.rows.isEmpty) throw Exception('A primeira aba está vazia.');

    String norm(String s) => s.trim().toLowerCase();

    String cellValueText(Data? cell) {
      final value = cell?.value;
      if (value == null) return '';
      if (value is TextCellValue) return value.value.text ?? '';
      if (value is IntCellValue) return value.value.toString();
      if (value is DoubleCellValue) return value.value.toString();
      return value.toString();
    }

    final headers = <String, int>{};
    for (var i = 0; i < sheet.rows.first.length; i++) {
      final value = cellValueText(sheet.rows.first[i]);
      headers[norm(value)] = i;
    }
    int? col(List<String> names) {
      for (final name in names) {
        if (headers.containsKey(norm(name))) return headers[norm(name)];
      }
      return null;
    }
    final codeCol = col(['SPX TN', 'Tracking Number', 'Código', 'Codigo']);
    final addressCol = col(['Destination Address', 'Endereço', 'Endereco']);
    final neighborhoodCol = col(['Bairro', 'Neighborhood']);
    final cityCol = col(['City', 'Cidade']);
    final latCol = col(['Latitude', 'Lat']);
    final lonCol = col(['Longitude', 'Lon', 'Lng']);
    final seqCol = col(['Sequence', 'Sequência', 'Sequencia']);
    final stopCol = col(['Stop']);

    if (addressCol == null || latCol == null || lonCol == null) {
      throw Exception('Não encontrei as colunas obrigatórias: Destination Address, Latitude e Longitude.');
    }

    String cellText(List<Data?> row, int? index) {
      if (index == null || index >= row.length) return '';
      return cellValueText(row[index]).trim();
    }

    double? number(List<Data?> row, int index) {
      if (index >= row.length) return null;

      final raw = row[index]?.value;
      if (raw == null) return null;

      if (raw is IntCellValue) {
        return raw.value.toDouble();
      }

      if (raw is DoubleCellValue) {
        return raw.value;
      }

      if (raw is TextCellValue) {
        return double.tryParse(
          (raw.value.text ?? '').trim().replaceAll(',', '.'),
        );
      }

      return double.tryParse(
        raw.toString().trim().replaceAll(',', '.'),
      );
    }

    final output = <DeliveryPackage>[];
    var ignored = 0;

    for (var r = 1; r < sheet.rows.length; r++) {
      final row = sheet.rows[r];

      if (row.every((c) => cellValueText(c).trim().isEmpty)) {
        continue;
      }

      final lat = number(row, latCol);
      final lon = number(row, lonCol);
      final address = cellText(row, addressCol);

      if (lat == null ||
          lon == null ||
          address.isEmpty ||
          lat < -90 ||
          lat > 90 ||
          lon < -180 ||
          lon > 180) {
        ignored++;
        continue;
      }

      output.add(DeliveryPackage(
        code: cellText(row, codeCol),
        address: address,
        neighborhood: cellText(row, neighborhoodCol),
        city: cellText(row, cityCol),
        lat: lat,
        lon: lon,
        originalSequence:
            seqCol == null ? null : number(row, seqCol)?.toInt(),
        sourceStop: cellText(row, stopCol),
      ));
    }

    if (output.isEmpty) {
      throw Exception(
        'Nenhuma linha válida com endereço e coordenadas foi encontrada.',
      );
    }

    return (output, ignored);
  }

  List<DeliveryStop> _groupStops(List<DeliveryPackage> packages) {
    final groups = <String, List<DeliveryPackage>>{};
    for (final p in packages) {
      // Stop do arquivo não é chave suficiente: pode se repetir em endereços distintos.
      final key = '${p.lat.toStringAsFixed(6)}|${p.lon.toStringAsFixed(6)}|${p.address.trim().toLowerCase()}';
      groups.putIfAbsent(key, () => []).add(p);
    }
    return groups.entries.map((entry) {
      final p = entry.value.first;
      return DeliveryStop(
        key: entry.key,
        address: p.address,
        neighborhood: p.neighborhood,
        city: p.city,
        point: LatLng(p.lat, p.lon),
        packages: entry.value,
      );
    }).toList();
  }

  Future<void> _useCurrentGps() async {
    setState(() => _loading = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) throw Exception('Ative a localização/GPS do aparelho.');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception('Permissão de localização não concedida.');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
      setState(() {
        _origin = LatLng(position.latitude, position.longitude);
        _loading = false;
        _status = 'Origem definida pela localização atual.';
      });
      _mapController.move(_origin!, 13);
    } catch (e) {
      setState(() {
        _loading = false;
        _status = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  double _distanceKm(LatLng a, LatLng b) {
    const earth = 6371.0;
    final dLat = _rad(b.latitude - a.latitude);
    final dLon = _rad(b.longitude - a.longitude);
    final x = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(a.latitude)) * math.cos(_rad(b.latitude)) *
        math.sin(dLon / 2) * math.sin(dLon / 2);
    return earth * 2 * math.atan2(math.sqrt(x), math.sqrt(1 - x));
  }

  double _rad(double deg) => deg * math.pi / 180;

  void _optimize() {
    if (_stops.isEmpty) {
      setState(() => _status = 'Importe uma planilha primeiro.');
      return;
    }
    if (_origin == null) {
      setState(() => _status = 'Defina a origem usando o GPS atual.');
      return;
    }
    final remaining = [..._stops];
    final ordered = <DeliveryStop>[];
    var current = _origin!;
    var total = 0.0;
    while (remaining.isNotEmpty) {
      remaining.sort((a, b) =>
          _distanceKm(current, a.point).compareTo(_distanceKm(current, b.point)));
      final next = remaining.removeAt(0);
      total += _distanceKm(current, next.point);
      ordered.add(next);
      current = next.point;
    }
    setState(() {
      _optimized = ordered;
      _estimatedKm = total;
      _status = 'Sequência sugerida calculada para $_vehicle.';
    });
    if (ordered.isNotEmpty) {
      _mapController.fitCamera(CameraFit.coordinates(
        coordinates: [_origin!, ...ordered.map((s) => s.point)],
        padding: const EdgeInsets.all(48),
      ));
    }
  }

  Future<void> _navigateTo(DeliveryStop stop) async {
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=${stop.point.latitude},${stop.point.longitude}&travelmode=driving',
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      setState(() => _status = 'Não foi possível abrir o aplicativo de mapas.');
    }
  }

  Future<void> _openFullRoute() async {
    if (_optimized.isEmpty || _origin == null) return;
    final points = [_origin!, ..._optimized.map((s) => s.point)];
    // Google Maps URLs têm limite prático de waypoints; abrir em blocos menores.
    final chunk = points.take(10).toList();
    final destination = chunk.last;
    final waypoints = chunk.length > 2
        ? '&waypoints=${chunk.sublist(1, chunk.length - 1).map((p) => '${p.latitude},${p.longitude}').join('|')}'
        : '';
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&origin=${chunk.first.latitude},${chunk.first.longitude}&destination=${destination.latitude},${destination.longitude}$waypoints&travelmode=driving',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final displayed = _optimized.isNotEmpty ? _optimized : _stops;
    final center = _origin ??
        (displayed.isNotEmpty ? displayed.first.point : const LatLng(-3.7275, -38.6619));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Otimizador de Rotas'),
        backgroundColor: _orange,
        foregroundColor: Colors.white,
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Tipo de veículo',
            icon: const Icon(Icons.directions_car_filled),
            onSelected: (v) => setState(() => _vehicle = v),
            itemBuilder: (_) => _vehicleTypes.map((v) =>
              PopupMenuItem(value: v, child: Text(v))).toList(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _loading ? null : _pickSpreadsheet,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Importar Excel'),
                ),
                OutlinedButton.icon(
                  onPressed: _loading ? null : _useCurrentGps,
                  icon: const Icon(Icons.my_location),
                  label: const Text('Usar GPS atual'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _loading ? null : _optimize,
                  icon: const Icon(Icons.route),
                  label: const Text('Otimizar rota'),
                ),
              ],
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_status, style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text('Veículo: $_vehicle  •  Pacotes: ${_packages.length}  •  Paradas: ${_stops.length}'),
                    if (_fileName != null) Text('Arquivo: $_fileName', maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (_ignoredRows > 0) Text('Linhas ignoradas por dados inválidos: $_ignoredRows'),
                    if (_estimatedKm != null) Text('Distância estimada em linha reta: ${_estimatedKm!.toStringAsFixed(1)} km'),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            flex: 5,
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(initialCenter: center, initialZoom: 12),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'br.com.otimizador.rotas',
                ),
                if (_optimized.isNotEmpty && _origin != null)
                  PolylineLayer(polylines: [
                    Polyline(points: [_origin!, ..._optimized.map((s) => s.point)],
                      strokeWidth: 4, color: _orange),
                  ]),
                MarkerLayer(markers: [
                  if (_origin != null)
                    Marker(point: _origin!, width: 42, height: 42,
                      child: const Icon(Icons.my_location, color: Colors.blue, size: 32)),
                  ...displayed.asMap().entries.map((entry) => Marker(
                    point: entry.value.point,
                    width: 36,
                    height: 36,
                    child: CircleAvatar(
                      backgroundColor: _orange,
                      child: Text('${entry.key + 1}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    ),
                  )),
                ]),
                const RichAttributionWidget(
                  attributions: [TextSourceAttribution('© OpenStreetMap contributors')],
                ),
              ],
            ),
          ),
          if (_optimized.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _openFullRoute,
                  icon: const Icon(Icons.map),
                  label: const Text('Abrir primeiro trecho no Google Maps'),
                ),
              ),
            ),
          Expanded(
            flex: 4,
            child: displayed.isEmpty
                ? const Center(child: Text('As paradas aparecerão aqui após importar o Excel.'))
                : ListView.builder(
                    itemCount: displayed.length,
                    itemBuilder: (context, index) {
                      final stop = displayed[index];
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: _optimized.isNotEmpty ? _orange : Colors.grey,
                          foregroundColor: Colors.white,
                          child: Text('${index + 1}'),
                        ),
                        title: Text(stop.address, maxLines: 2, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${stop.neighborhood} • ${stop.packages.length} pacote(s)'),
                        trailing: IconButton(
                          icon: const Icon(Icons.navigation),
                          onPressed: () => _navigateTo(stop),
                        ),
                        onTap: () => _mapController.move(stop.point, 16),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
