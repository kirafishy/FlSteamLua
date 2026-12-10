import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import 'semantics_updates.dart';

/// Keeps Windows AX updates out of the engine's nested-reparent transaction.
class FlSteamLuaBinding extends WidgetsFlutterBinding {
  FlSteamLuaBinding() {
    addSemanticsEnabledListener(() {
      if (!semanticsEnabled) _semantics.clear();
    });
    final dispatchAction = platformDispatcher.onSemanticsActionEvent!;
    platformDispatcher.onSemanticsActionEvent = (action) {
      for (final view in renderViews) {
        if (view.flutterView.viewId != action.viewId) continue;
        final owner = view.owner?.semanticsOwner;
        if (owner == null) return;
        final frameworkId = _semantics.frameworkId(action.nodeId, owner);
        if (frameworkId != null) {
          dispatchAction(action.copyWith(nodeId: frameworkId));
        }
        return;
      }
    };
  }

  final _semantics = _WindowsSemanticsTree();

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() =>
      WindowsSemanticsUpdateBuilder((updates, builder) {
        final owner = renderViews.single.owner!.semanticsOwner!;
        _semantics.emit(updates, builder, owner.rootSemanticsNode!);
      });
}

class _WindowsSemanticsTree {
  var _nextNativeId = 0;
  Map<int, int> _nativeIds = {};
  Map<int, int?> _parents = {};
  Map<int, List<int>> _nativeChildren = {};
  Map<int, SemanticsNodeUpdate> _updates = {};
  Map<int, SemanticsNode> _identities = {};
  final _frameworkIds = <int, SemanticsNode>{};

  int? frameworkId(int nativeId, SemanticsOwner owner) {
    final node = _frameworkIds[nativeId];
    return node != null && identical(owner.getSemanticsNode(node.id), node)
        ? node.id
        : null;
  }

  void clear() {
    _nativeIds.clear();
    _parents.clear();
    _nativeChildren.clear();
    _updates.clear();
    _identities.clear();
    _frameworkIds.clear();
    // A disabled native tree can outlive its Flutter semantics owner. Never
    // reuse retired native IDs when semantics is enabled again.
  }

  void emit(
    List<SemanticsNodeUpdate> updates,
    ui.SemanticsUpdateBuilder builder,
    SemanticsNode root,
  ) {
    final nodes = <int, SemanticsNode>{};
    void collect(SemanticsNode node) {
      nodes[node.id] = node;
      node.visitChildren((child) {
        collect(child);
        return true;
      });
    }

    collect(root);
    final traversalParents = <Object, SemanticsNode>{};
    for (final node in nodes.values) {
      final identifier = node.traversalParentIdentifier;
      if (identifier != null) traversalParents[identifier] = node;
    }

    final parents = <int, int?>{root.id: null};
    final expectedChildren = <int, List<int>>{};
    for (final node in nodes.values) {
      if (node.id == root.id || node.isMergedIntoParent) continue;
      final identifier = node.traversalChildIdentifier;
      var parent = identifier == null
          ? node.parent
          : traversalParents[identifier];
      while (parent != null && parent.isMergedIntoParent) {
        parent = parent.parent;
      }
      if (parent == null) continue;
      parents[node.id] = parent.id;
      (expectedChildren[parent.id] ??= []).add(node.id);
    }

    final currentUpdates = {for (final update in updates) update.id: update};
    SemanticsNodeUpdate? previousUpdate(int id) =>
        identical(_identities[id], nodes[id]) ? _updates[id] : null;
    final children = <int, List<int>>{};
    for (final id in parents.keys) {
      final expected = expectedChildren[id] ?? const <int>[];
      final ordered =
          (currentUpdates[id] ?? previousUpdate(id))?.traversalChildren;
      final seen = <int>{};
      children[id] = [
        if (ordered != null)
          for (final child in ordered)
            if (parents[child] == id && seen.add(child)) child,
        for (final child in expected)
          if (seen.add(child)) child,
      ];
    }

    final order = <int>[];
    final reachable = <int>{};
    void visit(int id) {
      if (!reachable.add(id)) return;
      order.add(id);
      for (final child in children[id]!) {
        visit(child);
      }
    }

    visit(root.id);

    // AXTree's preliminary removal deletes entire subtrees. A parent and its
    // descendants moving together must be published as new native nodes.
    final replaced = <int>{};
    void replaceSubtree(int id) {
      if (!replaced.add(id)) return;
      for (final child in children[id]!) {
        replaceSubtree(child);
      }
    }

    for (final id in order) {
      if (!identical(_identities[id], nodes[id]) ||
          (id != root.id && _parents[id] != parents[id])) {
        replaceSubtree(id);
      }
    }

    final nativeIds = <int, int>{root.id: 0};
    for (final id in order) {
      if (id == root.id) continue;
      nativeIds[id] = replaced.contains(id)
          ? _allocateNativeId()
          : _nativeIds[id]!;
    }

    final nativeChildren = <int, List<int>>{};
    final toSend = <int>{
      ...currentUpdates.keys.where(reachable.contains),
      ...replaced,
    };
    for (final id in order) {
      final mapped = [for (final child in children[id]!) nativeIds[child]!];
      nativeChildren[id] = mapped;
      if (!listEquals(mapped, _nativeChildren[id])) toSend.add(id);

      if (_nativeIds[id] == nativeIds[id]) {
        final oldParent = _parents[id];
        final parent = parents[id];
        if (_nativeIds[oldParent] != nativeIds[parent]) {
          throw StateError(
            'An existing Windows semantics node cannot change parent.',
          );
        }
      }
    }

    final nextUpdates = <int, SemanticsNodeUpdate>{};
    for (final id in order) {
      var update = currentUpdates[id] ?? previousUpdate(id);
      if (toSend.contains(id)) {
        update =
            currentUpdates[id] ??
            _snapshot(nodes[id]!, nodes, parents, children[id]!, builder);
        update.emit(
          builder,
          nativeIds[id]!,
          update.traversalParent < 0
              ? -1
              : nativeIds[update.traversalParent] ?? -1,
          nativeChildren[id]!,
          [
            for (final child in update.hitTestChildren)
              if (nativeIds.containsKey(child)) nativeIds[child]!,
          ],
        );
      }
      nextUpdates[id] = update!;
    }

    // Keep older aliases while their Flutter node is still visible: Windows
    // can deliver an action from the previous accessibility frame.
    final currentIdentities = Set<SemanticsNode>.identity()
      ..addAll(order.map((id) => nodes[id]!));
    _frameworkIds.removeWhere((_, node) => !currentIdentities.contains(node));
    for (final entry in nativeIds.entries) {
      _frameworkIds[entry.value] = nodes[entry.key]!;
    }
    _nativeIds = nativeIds;
    _parents = {for (final id in order) id: parents[id]};
    _nativeChildren = nativeChildren;
    _updates = nextUpdates;
    _identities = {for (final id in order) id: nodes[id]!};
  }

  int _allocateNativeId() {
    if (_nextNativeId == 0x7fffffff) {
      throw StateError('The Windows semantics node ID range is exhausted.');
    }
    return ++_nextNativeId;
  }

  SemanticsNodeUpdate _snapshot(
    SemanticsNode node,
    Map<int, SemanticsNode> nodes,
    Map<int, int?> parents,
    List<int> children,
    ui.SemanticsUpdateBuilder builder,
  ) {
    final data = node.getSemanticsData();
    for (final id in data.customSemanticsActionIds ?? const <int>[]) {
      final action = CustomSemanticsAction.getAction(id)!;
      builder.updateCustomAction(
        id: id,
        label: action.label,
        hint: action.hint,
        overrideId: action.action?.index ?? -1,
      );
    }
    final hitTestChildren = <int>[];
    if (!node.mergeAllDescendantsIntoThisNode) {
      node.visitChildren((child) {
        if (!child.isMergedIntoParent && parents.containsKey(child.id)) {
          hitTestChildren.add(child.id);
        }
        return true;
      });
    }
    final transform = node.traversalChildIdentifier == null
        ? data.transform ?? Matrix4.identity()
        : _traversalTransform(node, nodes[parents[node.id]]!);
    return SemanticsNodeUpdate.capture(
      id: node.id,
      flags: data.flagsCollection,
      actions: data.actions,
      maxValueLength: data.maxValueLength ?? -1,
      currentValueLength: data.currentValueLength ?? -1,
      textSelectionBase: data.textSelection?.baseOffset ?? -1,
      textSelectionExtent: data.textSelection?.extentOffset ?? -1,
      platformViewId: data.platformViewId ?? -1,
      scrollChildren: data.scrollChildCount ?? 0,
      scrollIndex: data.scrollIndex ?? 0,
      traversalParent: node.traversalChildIdentifier == null
          ? -1
          : parents[node.id]!,
      scrollPosition: data.scrollPosition ?? double.nan,
      scrollExtentMax: data.scrollExtentMax ?? double.nan,
      scrollExtentMin: data.scrollExtentMin ?? double.nan,
      rect: data.rect,
      identifier: data.identifier,
      label: data.attributedLabel.string,
      labelAttributes: data.attributedLabel.attributes,
      value: data.attributedValue.string,
      valueAttributes: data.attributedValue.attributes,
      increasedValue: data.attributedIncreasedValue.string,
      increasedValueAttributes: data.attributedIncreasedValue.attributes,
      decreasedValue: data.attributedDecreasedValue.string,
      decreasedValueAttributes: data.attributedDecreasedValue.attributes,
      hint: data.attributedHint.string,
      hintAttributes: data.attributedHint.attributes,
      tooltip: data.tooltip,
      textDirection: data.textDirection,
      transform: transform.storage,
      hitTestTransform: (data.transform ?? Matrix4.identity()).storage,
      childrenInTraversalOrder: Int32List.fromList(children),
      childrenInHitTestOrder: Int32List.fromList(
        hitTestChildren.reversed.toList(),
      ),
      additionalActions: Int32List.fromList(
        data.customSemanticsActionIds ?? [],
      ),
      headingLevel: data.headingLevel,
      linkUrl: data.linkUrl?.toString() ?? '',
      role: data.role,
      controlsNodes: data.controlsNodes?.toList(),
      validationResult: data.validationResult,
      hitTestBehavior: data.hitTestBehavior,
      inputType: data.inputType,
      locale: data.locale,
      minValue: data.minValue ?? '',
      maxValue: data.maxValue ?? '',
    );
  }

  Matrix4 _traversalTransform(SemanticsNode node, SemanticsNode parent) {
    Matrix4 toRoot(SemanticsNode node) {
      var result = Matrix4.identity();
      SemanticsNode? current = node;
      while (current != null) {
        final transform = current.transform;
        if (transform != null) {
          result = Matrix4.copy(transform)..multiply(result);
        }
        current = current.parent;
      }
      return result;
    }

    return (toRoot(parent)..invert())..multiply(toRoot(node));
  }
}
