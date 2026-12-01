import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/task_center.dart';
import '../manifests/manifest_models.dart';
import '../manifests/manifest_script_runner.dart';
import 'conversion_inputs.dart';
import 'lua_vdf_converter.dart';

/// File orchestration only. The bundled JS source owns the KS format and codec.
class KsLuaConverter {
  KsLuaConverter({
    Future<String> Function(String)? assetLoader,
    ManifestScriptRunner? runner,
  }) : _loadAsset = assetLoader ?? rootBundle.loadString,
       _runner = runner ?? const QuickJsManifestRunner();

  final Future<String> Function(String) _loadAsset;
  final ManifestScriptRunner _runner;

  Future<List<ConversionResult>> convertFiles(
    List<ConversionInput> inputs, {
    required String outputDirectory,
    TaskContext? task,
    String locale = 'en',
    bool deleteSource = false,
    bool overwrite = false,
    void Function(ConversionResult)? onResult,
  }) async {
    task?.checkCancelled();
    final script = await _loadAsset('assets/manifest_sources/keysteam.js');
    final results = <ConversionResult>[];
    for (var index = 0; index < inputs.length; index++) {
      task?.checkCancelled();
      final input = inputs[index];
      final target = File(
        p.join(outputDirectory, p.setExtension(input.relativePath, '.lua')),
      );
      try {
        if (p.extension(input.path).toLowerCase() != '.ks') {
          results.add(
            ConversionResult(
              input.path,
              error: 'invalid_content',
              errorCode: 'invalid_content',
            ),
          );
        } else if (p.equals(p.absolute(input.path), p.absolute(target.path))) {
          results.add(
            ConversionResult(
              input.path,
              error: 'source_output_same',
              errorCode: 'source_output_same',
            ),
          );
        } else if (!overwrite && await target.exists()) {
          results.add(
            ConversionResult(
              input.path,
              error: 'output_exists',
              errorCode: 'output_exists',
            ),
          );
        } else {
          final bytes = await File(input.path).readAsBytes();
          final text = utf8.decode(bytes);
          final hasBom =
              bytes.length >= 3 &&
              bytes[0] == 0xef &&
              bytes[1] == 0xbb &&
              bytes[2] == 0xbf;
          final result = await _runner.invoke(
            script: script,
            function: 'convert',
            params: const {},
            environment: {
              'locale': locale,
              'input': {'content': hasBom ? '\ufeff$text' : text},
            },
            request: (_) async => throw const ManifestSourceException(
              'script_error',
              'conversion_network_unavailable',
            ),
            log: (_) {},
            task: task,
          );
          task?.checkCancelled();
          if (result is! Map) {
            throw const ManifestSourceException(
              'script_error',
              'invalid_conversion_response',
            );
          }
          if (result['error'] case final String error) {
            throw ManifestSourceException(
              result['errorKind'] as String? ?? 'script_error',
              error,
            );
          }
          if (result['content'] case final String content) {
            await _writeOutput(
              target,
              content,
              overwrite: overwrite,
              task: task,
            );
            ConversionResult? deletionFailure;
            if (deleteSource) {
              try {
                await File(input.path).delete();
              } on FileSystemException catch (error) {
                deletionFailure = ConversionResult(
                  input.path,
                  output: target.path,
                  error: error.toString(),
                  errorCode: 'source_delete_failed',
                );
              }
            }
            results.add(
              deletionFailure ??
                  ConversionResult(input.path, output: target.path),
            );
          } else {
            throw const ManifestSourceException(
              'script_error',
              'invalid_conversion_response',
            );
          }
        }
      } on TaskCancelled {
        rethrow;
      } on FormatException {
        results.add(
          ConversionResult(
            input.path,
            error: 'invalid_content',
            errorCode: 'invalid_content',
          ),
        );
      } on ManifestSourceException catch (error) {
        task?.checkCancelled();
        results.add(
          ConversionResult(
            input.path,
            error: error.message,
            errorCode: switch (error.kind) {
              'script_error' || 'output_exists' => error.kind,
              _ => 'invalid_content',
            },
          ),
        );
      } on FileSystemException catch (error) {
        results.add(ConversionResult(input.path, error: error.toString()));
      }
      onResult?.call(results.last);
      task?.reportProgress(p.basename(input.path), (index + 1) / inputs.length);
    }
    return results;
  }

  Future<void> _writeOutput(
    File target,
    String content, {
    required bool overwrite,
    TaskContext? task,
  }) async {
    await target.parent.create(recursive: true);
    final temporary = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.'
      '${Random.secure().nextInt(0x100000000)}.tmp',
    );
    await temporary.create(exclusive: true);
    var reservedTarget = false;
    var published = false;
    try {
      await temporary.writeAsString(content, encoding: utf8, flush: true);
      task?.checkCancelled();
      if (!overwrite) {
        try {
          await target.create(exclusive: true);
          reservedTarget = true;
        } on FileSystemException {
          if (await target.exists()) {
            throw const ManifestSourceException(
              'output_exists',
              'output_exists',
            );
          }
          rethrow;
        }
      }
      // Rename publishes only complete content, replacing an existing Lua only
      // when requested (otherwise it replaces our exclusive empty reservation).
      await temporary.rename(target.path);
      published = true;
    } finally {
      if (!published) {
        if (reservedTarget) await target.delete();
        if (await temporary.exists()) await temporary.delete();
      }
    }
  }
}
