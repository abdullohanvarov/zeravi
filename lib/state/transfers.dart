import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../services/file_transfer.dart';

enum TransferState { queued, running, done, failed, cancelled }

class TransferJob {
  TransferJob(this.label, this.server, this._work);
  final String label, server;
  final Future<String> Function(TransferJob job) _work;
  final _completer = Completer<bool>();
  TransferState state = TransferState.queued;
  String detail = 'Waiting';
  int bytes = 0, total = 0;
  double speed = 0;
  bool cancelRequested = false;
  DateTime? _sampleTime;
  int _sampleBytes = 0;

  /// Completes with whether the job succeeded.
  Future<bool> get finished => _completer.future;
  bool get active =>
      state == TransferState.queued || state == TransferState.running;
  double? get fraction => total <= 0 ? null : (bytes / total).clamp(0, 1);
}

/// Runs transfers one after another so they do not compete for one channel.
class TransferQueue extends ChangeNotifier {
  final jobs = <TransferJob>[];
  final _waiting = Queue<TransferJob>();
  bool _running = false;
  DateTime _lastNotify = DateTime(0);

  TransferJob? get current =>
      jobs.where((job) => job.state == TransferState.running).firstOrNull;
  int get activeCount => jobs.where((job) => job.active).length;

  TransferJob add(
    String label,
    String server,
    Future<String> Function(TransferJob job) work,
  ) {
    final job = TransferJob(label, server, work);
    jobs.insert(0, job);
    _waiting.add(job);
    notifyListeners();
    unawaited(_pump());
    return job;
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    while (_waiting.isNotEmpty) {
      final job = _waiting.removeFirst();
      if (job.cancelRequested) {
        _finish(job, TransferState.cancelled, 'Cancelled');
        continue;
      }
      job
        ..state = TransferState.running
        ..detail = 'Preparing';
      notifyListeners();
      try {
        _finish(job, TransferState.done, await job._work(job));
      } on TransferCancelled {
        _finish(job, TransferState.cancelled, 'Cancelled');
      } catch (error) {
        job.cancelRequested
            ? _finish(job, TransferState.cancelled, 'Cancelled')
            : _finish(job, TransferState.failed, '$error');
      }
    }
    _running = false;
  }

  void _finish(TransferJob job, TransferState state, String detail) {
    job
      ..state = state
      ..detail = detail
      ..speed = 0;
    job._completer.complete(state == TransferState.done);
    notifyListeners();
  }

  void progress(TransferJob job, String detail, int bytes, int total) {
    final now = DateTime.now();
    job
      ..detail = detail
      ..bytes = bytes
      ..total = total;
    final since = job._sampleTime;
    if (since == null) {
      job._sampleTime = now;
    } else if (now.difference(since).inMilliseconds >= 700) {
      job.speed =
          (bytes - job._sampleBytes) /
          now.difference(since).inMilliseconds *
          1000;
      job._sampleTime = now;
      job._sampleBytes = bytes;
    }
    // Large files report thousands of chunks; repaint at most 10 times/second.
    if (now.difference(_lastNotify).inMilliseconds >= 100) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  void cancel(TransferJob job) {
    job.cancelRequested = true;
    if (job.state == TransferState.queued && _waiting.remove(job)) {
      _finish(job, TransferState.cancelled, 'Cancelled');
    }
    notifyListeners();
  }

  void clearFinished() {
    jobs.removeWhere((job) => !job.active);
    notifyListeners();
  }
}
