/// 跨平台选中的只读文件流；大小先行返回，读取时由调用方按上限校验。
typedef PickedFileSource = ({
  String name,
  int length,
  Stream<List<int>> Function() openRead,
});

/// 已选/拖入文件路径的打开与释放端口；presentation 经 PlatformPorts 使用。
abstract interface class PlatformFileSourcePort {
  Future<PickedFileSource?> openPath(String path);
  Future<void> release(PickedFileSource source);
}