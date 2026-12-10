import 'dart:typed_data';
import 'dart:ui' as ui;

/// Emits one semantics batch with native IDs selected by the integration layer.
typedef SemanticsBatchEmitter = void Function(
  List<SemanticsNodeUpdate> nodes,
  ui.SemanticsUpdateBuilder nativeBuilder,
);

typedef _SemanticsNodeEmitter = void Function(
  ui.SemanticsUpdateBuilder builder,
  int nativeId,
  int nativeTraversalParent,
  Int32List nativeTraversalChildren,
  Int32List nativeHitTestChildren,
);

/// The narrow view of one outgoing node update used for graph normalization.
///
/// Other semantics fields remain private to the captured emit closure and are
/// replayed exactly as they were presented to the framework builder.
class SemanticsNodeUpdate {
  factory SemanticsNodeUpdate.capture({
    required int id,
    required ui.SemanticsFlags flags,
    required int actions,
    required int maxValueLength,
    required int currentValueLength,
    required int textSelectionBase,
    required int textSelectionExtent,
    required int platformViewId,
    required int scrollChildren,
    required int scrollIndex,
    required int traversalParent,
    required double scrollPosition,
    required double scrollExtentMax,
    required double scrollExtentMin,
    required ui.Rect rect,
    required String identifier,
    required String label,
    required List<ui.StringAttribute> labelAttributes,
    required String value,
    required List<ui.StringAttribute> valueAttributes,
    required String increasedValue,
    required List<ui.StringAttribute> increasedValueAttributes,
    required String decreasedValue,
    required List<ui.StringAttribute> decreasedValueAttributes,
    required String hint,
    required List<ui.StringAttribute> hintAttributes,
    required String tooltip,
    required ui.TextDirection? textDirection,
    required Float64List transform,
    required Float64List hitTestTransform,
    required Int32List childrenInTraversalOrder,
    required Int32List childrenInHitTestOrder,
    required Int32List additionalActions,
    int headingLevel = 0,
    String linkUrl = '',
    ui.SemanticsRole role = ui.SemanticsRole.none,
    required List<String>? controlsNodes,
    ui.SemanticsValidationResult validationResult =
        ui.SemanticsValidationResult.none,
    ui.SemanticsHitTestBehavior hitTestBehavior =
        ui.SemanticsHitTestBehavior.defer,
    required ui.SemanticsInputType inputType,
    required ui.Locale? locale,
    required String minValue,
    required String maxValue,
  }) {
    final flagsSnapshot = flags.copyWith();
    final labelAttributesSnapshot = _attributes(labelAttributes);
    final valueAttributesSnapshot = _attributes(valueAttributes);
    final increasedValueAttributesSnapshot = _attributes(
      increasedValueAttributes,
    );
    final decreasedValueAttributesSnapshot = _attributes(
      decreasedValueAttributes,
    );
    final hintAttributesSnapshot = _attributes(hintAttributes);
    final transformSnapshot = Float64List.fromList(transform);
    final hitTestTransformSnapshot = Float64List.fromList(hitTestTransform);
    final additionalActionsSnapshot = Int32List.fromList(additionalActions);
    final controlsNodesSnapshot = controlsNodes == null
        ? null
        : List<String>.unmodifiable(controlsNodes);
    final traversalChildrenSnapshot = List<int>.unmodifiable(
      childrenInTraversalOrder,
    );
    final hitTestChildrenSnapshot = List<int>.unmodifiable(
      childrenInHitTestOrder,
    );

    return SemanticsNodeUpdate._(
      id,
      traversalParent,
      traversalChildrenSnapshot,
      hitTestChildrenSnapshot,
      (
        builder,
        nativeId,
        nativeTraversalParent,
        nativeTraversalChildren,
        nativeHitTestChildren,
      ) {
        builder.updateNode(
          id: nativeId,
          flags: flagsSnapshot,
          actions: actions,
          maxValueLength: maxValueLength,
          currentValueLength: currentValueLength,
          textSelectionBase: textSelectionBase,
          textSelectionExtent: textSelectionExtent,
          platformViewId: platformViewId,
          scrollChildren: scrollChildren,
          scrollIndex: scrollIndex,
          traversalParent: nativeTraversalParent,
          scrollPosition: scrollPosition,
          scrollExtentMax: scrollExtentMax,
          scrollExtentMin: scrollExtentMin,
          rect: rect,
          identifier: identifier,
          label: label,
          labelAttributes: labelAttributesSnapshot,
          value: value,
          valueAttributes: valueAttributesSnapshot,
          increasedValue: increasedValue,
          increasedValueAttributes: increasedValueAttributesSnapshot,
          decreasedValue: decreasedValue,
          decreasedValueAttributes: decreasedValueAttributesSnapshot,
          hint: hint,
          hintAttributes: hintAttributesSnapshot,
          tooltip: tooltip,
          textDirection: textDirection,
          transform: transformSnapshot,
          hitTestTransform: hitTestTransformSnapshot,
          childrenInTraversalOrder: nativeTraversalChildren,
          childrenInHitTestOrder: nativeHitTestChildren,
          additionalActions: additionalActionsSnapshot,
          headingLevel: headingLevel,
          linkUrl: linkUrl,
          role: role,
          controlsNodes: controlsNodesSnapshot,
          validationResult: validationResult,
          hitTestBehavior: hitTestBehavior,
          inputType: inputType,
          locale: locale,
          minValue: minValue,
          maxValue: maxValue,
        );
      },
    );
  }

  SemanticsNodeUpdate._(
    this.id,
    this.traversalParent,
    this.traversalChildren,
    this.hitTestChildren,
    this._emit,
  );

  final int id;
  final int traversalParent;
  final List<int> traversalChildren;
  final List<int> hitTestChildren;
  final _SemanticsNodeEmitter _emit;

  /// Replays this node using the integration layer's native graph IDs.
  void emit(
    ui.SemanticsUpdateBuilder builder,
    int nativeId,
    int nativeTraversalParent,
    List<int> nativeTraversalChildren,
    List<int> nativeHitTestChildren,
  ) {
    _emit(
      builder,
      nativeId,
      nativeTraversalParent,
      Int32List.fromList(nativeTraversalChildren),
      Int32List.fromList(nativeHitTestChildren),
    );
  }

  static List<ui.StringAttribute> _attributes(List<ui.StringAttribute> value) =>
      List<ui.StringAttribute>.unmodifiable(value);
}

/// Records one outgoing semantics batch and replays it through dart:ui.
///
/// The batch emitter owns native ID allocation, parent selection, and record
/// replay. The builder preserves the framework's non-structural fields.
class WindowsSemanticsUpdateBuilder implements ui.SemanticsUpdateBuilder {
  WindowsSemanticsUpdateBuilder(this._emitBatch);

  final SemanticsBatchEmitter _emitBatch;
  final List<SemanticsNodeUpdate> _nodes = <SemanticsNodeUpdate>[];
  final List<_CustomActionRecord> _customActions = <_CustomActionRecord>[];
  bool _built = false;

  @override
  void updateNode({
    required int id,
    required ui.SemanticsFlags flags,
    required int actions,
    required int maxValueLength,
    required int currentValueLength,
    required int textSelectionBase,
    required int textSelectionExtent,
    required int platformViewId,
    required int scrollChildren,
    required int scrollIndex,
    required int traversalParent,
    required double scrollPosition,
    required double scrollExtentMax,
    required double scrollExtentMin,
    required ui.Rect rect,
    required String identifier,
    required String label,
    required List<ui.StringAttribute> labelAttributes,
    required String value,
    required List<ui.StringAttribute> valueAttributes,
    required String increasedValue,
    required List<ui.StringAttribute> increasedValueAttributes,
    required String decreasedValue,
    required List<ui.StringAttribute> decreasedValueAttributes,
    required String hint,
    required List<ui.StringAttribute> hintAttributes,
    required String tooltip,
    required ui.TextDirection? textDirection,
    required Float64List transform,
    required Float64List hitTestTransform,
    required Int32List childrenInTraversalOrder,
    required Int32List childrenInHitTestOrder,
    required Int32List additionalActions,
    int headingLevel = 0,
    String linkUrl = '',
    ui.SemanticsRole role = ui.SemanticsRole.none,
    required List<String>? controlsNodes,
    ui.SemanticsValidationResult validationResult =
        ui.SemanticsValidationResult.none,
    ui.SemanticsHitTestBehavior hitTestBehavior =
        ui.SemanticsHitTestBehavior.defer,
    required ui.SemanticsInputType inputType,
    required ui.Locale? locale,
    required String minValue,
    required String maxValue,
  }) {
    _ensureMutable();
    _nodes.add(
      SemanticsNodeUpdate.capture(
        id: id,
        flags: flags,
        actions: actions,
        maxValueLength: maxValueLength,
        currentValueLength: currentValueLength,
        textSelectionBase: textSelectionBase,
        textSelectionExtent: textSelectionExtent,
        platformViewId: platformViewId,
        scrollChildren: scrollChildren,
        scrollIndex: scrollIndex,
        traversalParent: traversalParent,
        scrollPosition: scrollPosition,
        scrollExtentMax: scrollExtentMax,
        scrollExtentMin: scrollExtentMin,
        rect: rect,
        identifier: identifier,
        label: label,
        labelAttributes: labelAttributes,
        value: value,
        valueAttributes: valueAttributes,
        increasedValue: increasedValue,
        increasedValueAttributes: increasedValueAttributes,
        decreasedValue: decreasedValue,
        decreasedValueAttributes: decreasedValueAttributes,
        hint: hint,
        hintAttributes: hintAttributes,
        tooltip: tooltip,
        textDirection: textDirection,
        transform: transform,
        hitTestTransform: hitTestTransform,
        childrenInTraversalOrder: childrenInTraversalOrder,
        childrenInHitTestOrder: childrenInHitTestOrder,
        additionalActions: additionalActions,
        headingLevel: headingLevel,
        linkUrl: linkUrl,
        role: role,
        controlsNodes: controlsNodes,
        validationResult: validationResult,
        hitTestBehavior: hitTestBehavior,
        inputType: inputType,
        locale: locale,
        minValue: minValue,
        maxValue: maxValue,
      ),
    );
  }

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {
    _ensureMutable();
    _customActions.add(
      _CustomActionRecord(
        id: id,
        label: label,
        hint: hint,
        overrideId: overrideId,
      ),
    );
  }

  @override
  ui.SemanticsUpdate build() {
    _ensureMutable();
    _built = true;

    final delegate = ui.SemanticsUpdateBuilder();
    _emitBatch(List<SemanticsNodeUpdate>.unmodifiable(_nodes), delegate);
    for (final action in _customActions) {
      action.emit(delegate);
    }
    return delegate.build();
  }

  void _ensureMutable() {
    if (_built) {
      throw StateError(
        'A WindowsSemanticsUpdateBuilder cannot be used after build().',
      );
    }
  }
}

class _CustomActionRecord {
  const _CustomActionRecord({
    required this.id,
    required this.label,
    required this.hint,
    required this.overrideId,
  });

  final int id;
  final String? label;
  final String? hint;
  final int overrideId;

  void emit(ui.SemanticsUpdateBuilder builder) {
    builder.updateCustomAction(
      id: id,
      label: label,
      hint: hint,
      overrideId: overrideId,
    );
  }
}
