import 'dart:convert';

import 'remote_session.dart';

class ServiceUnit {
  const ServiceUnit(
    this.name,
    this.load,
    this.active,
    this.sub,
    this.description,
  );
  final String name, load, active, sub, description;
  bool get running => active == 'active';
  bool get failed => active == 'failed';
}

class ContainerInfo {
  const ContainerInfo({
    required this.id,
    required this.name,
    required this.image,
    required this.state,
    required this.status,
    required this.ports,
  });
  final String id, name, image, state, status, ports;
  bool get running => state == 'running';
}

class ListeningPort {
  const ListeningPort(this.protocol, this.address, this.port, this.process);
  final String protocol, address, process;
  final int port;
  bool get public => !(address.startsWith('127.') || address == '[::1]');
}

enum ServiceAction { start, stop, restart, enable, disable }

enum ContainerAction { start, stop, restart }

/// Structured access to systemd, Docker, processes and sockets over SSH.
/// Every variable part of a command is validated or quoted.
class ServerAdmin {
  const ServerAdmin(this.remote);
  final RemoteSession remote;

  static List<ServiceUnit> parseUnits(String output) => [
    for (final line in const LineSplitter().convert(output))
      if (RegExp(r'^[●*x\s]*(\S+\.service)\s+(\S+)\s+(\S+)\s+(\S+)\s*(.*)$')
              .firstMatch(line)
          case final match?)
        ServiceUnit(
          match[1]!,
          match[2]!,
          match[3]!,
          match[4]!,
          match[5]!.trim(),
        ),
  ];

  Future<List<ServiceUnit>> services() async => parseUnits(
    await remote.check(
      'systemctl list-units --type=service --all --no-legend --no-pager --plain --full',
    ),
  );

  static String _unit(String name) {
    if (!RegExp(r'^[a-zA-Z0-9:_.\\@-]+\.service$').hasMatch(name) ||
        name.startsWith('-')) {
      throw const CommandFailed('Unexpected service name.');
    }
    return shellQuote(name);
  }

  String serviceCommand(ServiceAction action, String unit) =>
      '${remote.isRoot ? '' : 'sudo '}systemctl ${action.name} ${_unit(unit)}';

  Future<void> service(ServiceAction action, String unit) => remote.check(
    '${remote.sudo}systemctl ${action.name} ${_unit(unit)}',
    timeout: const Duration(minutes: 2),
  );

  Future<String> serviceLogs(String unit, {int lines = 300}) async {
    final command =
        'journalctl -u ${_unit(unit)} -n $lines --no-pager -o short-iso';
    // Prefer elevated logs, then whatever the user may read.
    final elevated = await remote.run('${remote.sudo}$command');
    return elevated.ok ? elevated.stdout : remote.check(command);
  }

  String followServiceCommand(String unit) =>
      '${remote.isRoot ? '' : 'sudo '}journalctl -u ${_unit(unit)} -n 100 -f';

  static List<ContainerInfo> parseContainers(String output) => [
    for (final line in const LineSplitter().convert(output))
      if (line.trim().startsWith('{'))
        if (jsonDecode(line) case final Map<String, dynamic> map)
          ContainerInfo(
            id: '${map['ID'] ?? ''}',
            name: '${map['Names'] ?? ''}',
            image: '${map['Image'] ?? ''}',
            state: '${map['State'] ?? ''}'.toLowerCase(),
            status: '${map['Status'] ?? ''}',
            ports: '${map['Ports'] ?? ''}',
          ),
  ];

  /// Returns null when Docker is not installed.
  Future<List<ContainerInfo>?> containers() async {
    if (!(await remote.run('command -v docker')).ok) return null;
    const command = "docker ps -a --no-trunc --format '{{json .}}'";
    final direct = await remote.run(command);
    if (direct.ok) return parseContainers(direct.stdout);
    return parseContainers(await remote.check('${remote.sudo}$command'));
  }

  static String _container(String id) {
    if (!RegExp(r'^[a-f0-9]{12,64}$').hasMatch(id)) {
      throw const CommandFailed('Unexpected container id.');
    }
    return id;
  }

  Future<String> _docker(String arguments, {Duration? timeout}) async {
    final limit = timeout ?? const Duration(seconds: 30);
    final direct = await remote.run('docker $arguments 2>&1', timeout: limit);
    if (direct.ok) return direct.stdout;
    if (!direct.stdout.contains('permission denied') || remote.isRoot) {
      throw CommandFailed(direct.stdout.trim());
    }
    return remote.check('${remote.sudo}docker $arguments 2>&1', timeout: limit);
  }

  Future<void> container(ContainerAction action, String id) => _docker(
    '${action.name} ${_container(id)}',
    timeout: const Duration(minutes: 2),
  );

  Future<String> containerLogs(String id) =>
      _docker('logs --tail 300 ${_container(id)}');

  /// Interactive shell command, falling back to sudo when needed.
  String containerShell(String id) {
    final target = _container(id);
    const shell = "sh -c 'command -v bash >/dev/null && exec bash || exec sh'";
    return remote.isRoot
        ? 'docker exec -it $target $shell'
        : 'if docker info >/dev/null 2>&1; then docker exec -it $target $shell; else sudo docker exec -it $target $shell; fi';
  }

  /// Sends SIGTERM, or SIGKILL when [force] is set.
  Future<void> kill(int pid, {bool force = false}) async {
    if (pid < 2) throw const CommandFailed('Refusing to stop this process.');
    final command = 'kill -${force ? 'KILL' : 'TERM'} $pid';
    if ((await remote.run(command)).ok) return;
    await remote.check('${remote.sudo}$command');
  }

  static List<ListeningPort> parsePorts(String output) {
    final result = <ListeningPort>[];
    final seen = <String>{};
    for (final line in const LineSplitter().convert(output)) {
      final fields = line.trim().split(RegExp(r'\s+'));
      if (fields.length < 5 || !fields[0].startsWith(RegExp('tcp|udp'))) {
        continue;
      }
      final local = fields[4];
      final split = local.lastIndexOf(':');
      final port = split < 0 ? null : int.tryParse(local.substring(split + 1));
      if (port == null) continue;
      final address = local.substring(0, split);
      final process = RegExp(r'\(\("([^"]+)"').firstMatch(line)?[1] ?? '';
      if (seen.add('${fields[0]} $local')) {
        result.add(ListeningPort(fields[0], address, port, process));
      }
    }
    return result..sort((a, b) => a.port.compareTo(b.port));
  }

  Future<List<ListeningPort>> ports() async {
    final elevated = await remote.run('${remote.sudo}ss -tulnpH');
    return parsePorts(
      elevated.ok ? elevated.stdout : await remote.check('ss -tulnpH'),
    );
  }

  /// Finds names (or file contents) below [directory], capped for safety.
  Future<List<String>> search(
    String directory,
    String query, {
    required bool contents,
  }) async {
    final root = shellQuote(directory);
    final command = contents
        ? 'grep -rIlF --exclude-dir=.git --exclude-dir=node_modules -- ${shellQuote(query)} $root 2>/dev/null | head -n 300'
        : 'find $root -xdev -iname ${shellQuote('*${query.replaceAllMapped(RegExp(r'[\\*?\[\]]'), (m) => '\\${m[0]}')}*')} 2>/dev/null | head -n 300';
    final result = await remote.run(
      command,
      timeout: const Duration(seconds: 60),
    );
    return const LineSplitter().convert(result.stdout);
  }

  Future<String> compress(
    String directory,
    List<String> names,
    String target,
  ) => remote.check(
    'cd ${shellQuote(directory)} && [ ! -e ${shellQuote(target)} ] && '
    'tar -czf ${shellQuote(target)} -- ${names.map(shellQuote).join(' ')}',
    timeout: const Duration(minutes: 10),
  );

  static bool isArchive(String name) =>
      RegExp(r'\.(zip|tar|tar\.(gz|xz|bz2|zst)|tgz|txz|tbz2)$')
          .hasMatch(name.toLowerCase());

  /// Extracts into a new folder so existing files are never overwritten.
  Future<String> extract(String directory, String name) async {
    final base = name.replaceFirst(
      RegExp(
        r'\.(zip|tar|tar\.(gz|xz|bz2|zst)|tgz|txz|tbz2)$',
        caseSensitive: false,
      ),
      '',
    );
    final folder = shellQuote('./$base');
    final file = shellQuote('../$name');
    final tool = name.toLowerCase().endsWith('.zip')
        ? 'unzip -q $file'
        : 'tar -xf $file';
    await remote.check(
      'cd ${shellQuote(directory)} && mkdir $folder && cd $folder && $tool',
      timeout: const Duration(minutes: 10),
    );
    return base;
  }

  Future<void> chmod(String path, String mode, {bool recursive = false}) {
    if (!RegExp(r'^[0-7]{3,4}$').hasMatch(mode)) {
      throw const CommandFailed('Use a mode such as 644 or 755.');
    }
    return remote.check(
      'chmod ${recursive ? '-R ' : ''}$mode -- ${shellQuote(path)}',
    );
  }
}
