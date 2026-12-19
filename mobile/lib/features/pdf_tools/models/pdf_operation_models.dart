import 'dart:typed_data';
import 'package:flutter/material.dart';

/// Supported vector shape types for Add Shapes PDF tool.
enum ShapeType {
  rectangle,
  square,
  circle,
  oval,
  line,
  arrow,
  triangle,
  polygon,
  freehand;

  String get label {
    switch (this) {
      case ShapeType.rectangle:
        return 'Rectangle';
      case ShapeType.square:
        return 'Square';
      case ShapeType.circle:
        return 'Circle';
      case ShapeType.oval:
        return 'Oval';
      case ShapeType.line:
        return 'Straight Line';
      case ShapeType.arrow:
        return 'Arrow';
      case ShapeType.triangle:
        return 'Triangle';
      case ShapeType.polygon:
        return 'Polygon';
      case ShapeType.freehand:
        return 'Freehand';
    }
  }

  IconData get icon {
    switch (this) {
      case ShapeType.rectangle:
        return Icons.crop_landscape_rounded;
      case ShapeType.square:
        return Icons.crop_square_rounded;
      case ShapeType.circle:
        return Icons.circle_outlined;
      case ShapeType.oval:
        return Icons.panorama_fish_eye_rounded;
      case ShapeType.line:
        return Icons.horizontal_rule_rounded;
      case ShapeType.arrow:
        return Icons.arrow_right_alt_rounded;
      case ShapeType.triangle:
        return Icons.change_history_rounded;
      case ShapeType.polygon:
        return Icons.hexagon_outlined;
      case ShapeType.freehand:
        return Icons.gesture_rounded;
    }
  }
}

/// Fill mode for PDF vector shapes.
enum ShapeFillMode {
  transparent, // Outline only
  lightTint,   // 25% opacity color fill with solid outline
  solid;       // 100% solid color fill

  String get label {
    switch (this) {
      case ShapeFillMode.transparent:
        return 'Transparent (Outline)';
      case ShapeFillMode.lightTint:
        return 'Light Tint (25%)';
      case ShapeFillMode.solid:
        return 'Solid Fill';
    }
  }
}

/// Model representing a vector shape to draw into a real PDF page.
class PdfShapeOverlayModel {
  final String id;
  final ShapeType type;
  final int pageNumber; // 1-based index
  final double x; // PDF points
  final double y; // PDF points
  final double width; // PDF points
  final double height; // PDF points
  final Color strokeColor;
  final Color? fillColor;
  final double strokeWidth;
  final ShapeFillMode fillMode;
  final double opacity; // 0.1 to 1.0
  final double rotation; // Degrees
  final bool applyToAllPages;
  final List<int>? targetPages;
  final List<Offset>? freehandPoints;

  const PdfShapeOverlayModel({
    required this.id,
    required this.type,
    this.pageNumber = 1,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.strokeColor = const Color(0xFF0E8A44),
    this.fillColor,
    this.strokeWidth = 2.0,
    this.fillMode = ShapeFillMode.transparent,
    this.opacity = 1.0,
    this.rotation = 0.0,
    this.applyToAllPages = false,
    this.targetPages,
    this.freehandPoints,
  });

  PdfShapeOverlayModel copyWith({
    String? id,
    ShapeType? type,
    int? pageNumber,
    double? x,
    double? y,
    double? width,
    double? height,
    Color? strokeColor,
    Color? fillColor,
    double? strokeWidth,
    ShapeFillMode? fillMode,
    double? opacity,
    double? rotation,
    bool? applyToAllPages,
    List<int>? targetPages,
  }) {
    return PdfShapeOverlayModel(
      id: id ?? this.id,
      type: type ?? this.type,
      pageNumber: pageNumber ?? this.pageNumber,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      strokeColor: strokeColor ?? this.strokeColor,
      fillColor: fillColor ?? this.fillColor,
      strokeWidth: strokeWidth ?? this.strokeWidth,
      fillMode: fillMode ?? this.fillMode,
      opacity: opacity ?? this.opacity,
      rotation: rotation ?? this.rotation,
      applyToAllPages: applyToAllPages ?? this.applyToAllPages,
      targetPages: targetPages ?? this.targetPages,
    );
  }
}

/// Model representing an image or stamp to embed into a real PDF page.
class PdfImageOverlayModel {
  final String id;
  final Uint8List imageBytes;
  final String? imageName;
  final int pageNumber; // 1-based index
  final double x; // PDF points
  final double y; // PDF points
  final double width; // PDF points
  final double height; // PDF points
  final double rotation; // Degrees: 0, 90, 180, 270
  final double opacity; // 0.1 to 1.0
  final bool applyToAllPages;
  final List<int>? targetPages;

  const PdfImageOverlayModel({
    required this.id,
    required this.imageBytes,
    this.imageName,
    this.pageNumber = 1,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.opacity = 1.0,
    this.applyToAllPages = false,
    this.targetPages,
  });

  PdfImageOverlayModel copyWith({
    String? id,
    Uint8List? imageBytes,
    String? imageName,
    int? pageNumber,
    double? x,
    double? y,
    double? width,
    double? height,
    double? rotation,
    double? opacity,
    bool? applyToAllPages,
    List<int>? targetPages,
  }) {
    return PdfImageOverlayModel(
      id: id ?? this.id,
      imageBytes: imageBytes ?? this.imageBytes,
      imageName: imageName ?? this.imageName,
      pageNumber: pageNumber ?? this.pageNumber,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      rotation: rotation ?? this.rotation,
      opacity: opacity ?? this.opacity,
      applyToAllPages: applyToAllPages ?? this.applyToAllPages,
      targetPages: targetPages ?? this.targetPages,
    );
  }
}
