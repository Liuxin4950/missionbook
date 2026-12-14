/// 跨平台选中的只读文件流；大小先行返回，读取时由调用方按上限校验。
typedef PickedFileSource = ({
  String name,
  int length,
  Stream<List<int>> Function() openRead,
});