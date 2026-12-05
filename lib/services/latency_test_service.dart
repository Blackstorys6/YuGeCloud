import 'dart:io';
import '../models/server_node.dart';

/// 延迟测试服务
class LatencyTestService {
  /// 测试单个节点的延迟
  Future<int?> testLatency(ServerNode node,
      {Duration timeout = const Duration(seconds: 5)}) async {
    final stopwatch = Stopwatch()..start();
    print('[LatencyTest] 开始：${node.name}');
    print('[LatencyTest] 目标地址：${node.address}:${node.port}');
    print('[LatencyTest] 协议：${node.protocol}，超时：${timeout.inSeconds}s');

    try {
      final addresses = await InternetAddress.lookup(node.address);
      print(
          '[LatencyTest] DNS 解析结果：${addresses.map((a) => '${a.address} (${a.type.name})').join(', ')}');

      final socket = await Socket.connect(
        node.address,
        node.port,
        timeout: timeout,
      ).timeout(timeout);

      stopwatch.stop();
      final latency = stopwatch.elapsedMilliseconds;
      print('[LatencyTest] TCP 连接成功：${stopwatch.elapsedMilliseconds}ms');

      await socket.close();
      return latency;
    } catch (e, stackTrace) {
      stopwatch.stop();
      print('[LatencyTest] 连接失败：${node.name}');
      print('[LatencyTest] 耗时：${stopwatch.elapsedMilliseconds}ms');
      print('[LatencyTest] 异常类型：${e.runtimeType}');
      print('[LatencyTest] 异常内容：$e');
      print('[LatencyTest] 堆栈：$stackTrace');
      return null;
    }
  }

  /// ICMP ping 测延迟（用于 Hysteria2 等 UDP 节点，TCP 连接测不了）
  Future<int?> testIcmp(
    ServerNode node, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!Platform.isAndroid && !Platform.isLinux) return null;
    try {
      final exe = Platform.isAndroid ? '/system/bin/ping' : 'ping';
      final r = await Process.run(exe, [
        '-c',
        '1',
        '-W',
        '2',
        node.address.trim(),
      ]).timeout(timeout + const Duration(seconds: 1));
      if (r.exitCode != 0) return null;
      final m =
          RegExp(r'time[=<]\s*([0-9.]+)\s*ms').firstMatch(r.stdout.toString());
      if (m == null) return null;
      final ms = double.tryParse(m.group(1)!);
      if (ms == null) return null;
      final v = ms.round();
      return v < 1 ? 1 : v;
    } catch (e) {
      return null;
    }
  }

  /// 批量测试节点延迟
  Future<void> testNodesLatency(
    List<ServerNode> nodes, {
    Function(ServerNode, int?)? onProgress,
  }) async {
    for (var node in nodes) {
      final latency = await testLatency(node);
      node.latency = latency;

      if (onProgress != null) {
        onProgress(node, latency);
      }
    }
  }

  /// 找到延迟最低的节点
  ServerNode? findBestNode(List<ServerNode> nodes) {
    if (nodes.isEmpty) return null;

    // 过滤掉延迟为null的节点
    final validNodes = nodes.where((node) => node.latency != null).toList();

    if (validNodes.isEmpty) return null;

    // 按延迟排序，返回最低延迟的节点
    validNodes
        .sort((a, b) => (a.latency ?? 999999).compareTo(b.latency ?? 999999));

    return validNodes.first;
  }
}
