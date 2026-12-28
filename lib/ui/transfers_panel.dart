import '../state/transfers.dart';
import 'kit.dart';

class TransfersPanel extends StatelessWidget {
  const TransfersPanel({super.key, required this.queue, required this.onClose});
  final TransferQueue queue;
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) => Material(
    elevation: 12,
    color: context.z.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: context.z.line),
    ),
    child: SizedBox(
      width: 380,
      height: 320,
      child: ListenableBuilder(
        listenable: queue,
        builder: (context, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Transfers',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: queue.jobs.any((job) => !job.active)
                        ? queue.clearFinished
                        : null,
                    child: const Text('Clear finished'),
                  ),
                  Act(Icons.close, 'Close', onClose),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: queue.jobs.isEmpty
                  ? const EmptyState(
                      Icons.swap_vert,
                      'No transfers yet',
                      'Drop files from your computer onto a remote folder to upload them.',
                    )
                  : ListView.separated(
                      itemCount: queue.jobs.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, i) => _job(context, queue.jobs[i]),
                    ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _job(BuildContext context, TransferJob job) {
    final z = context.z;
    final (icon, color) = switch (job.state) {
      TransferState.queued => (Icons.schedule, z.muted),
      TransferState.running => (Icons.swap_vert, z.accent),
      TransferState.done => (Icons.check_circle_outline, z.good),
      TransferState.failed => (Icons.error_outline, z.bad),
      TransferState.cancelled => (Icons.block, z.muted),
    };
    final running = job.state == TransferState.running;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(job.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                Tooltip(
                  message: job.detail,
                  child: Text(
                    running && job.total > 0
                        ? '${humanBytes(job.bytes)} of ${humanBytes(job.total)}${job.speed > 0 ? ', ${humanBytes(job.speed)}/s' : ''}'
                        : '${job.server}: ${job.detail}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (running)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: LinearProgressIndicator(
                      value: job.fraction,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ),
          ),
          if (job.active)
            Act(
              Icons.close,
              'Cancel transfer',
              job.cancelRequested ? null : () => queue.cancel(job),
            ),
        ],
      ),
    );
  }
}
