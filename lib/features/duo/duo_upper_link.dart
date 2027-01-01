import 'package:flutter/foundation.dart';

/// 引擎 A 侧：上屏给下屏的两样东西——「现在是不是静态歌词」和下屏发来的翻页请求。
///
/// 下屏（引擎 B）只能经 [DuoSession] 够到上屏，而上屏路由手里没有会话句柄，
/// 两边在这里会合。进程里同时只有一个双屏会话，所以做成单例；测试用 [reset]。
class DuoUpperLink extends ChangeNotifier {
  DuoUpperLink._();

  static final DuoUpperLink instance = DuoUpperLink._();

  Object? _claimant;

  /// 上屏正在显示没有时间轴的静态歌词，下屏可以翻页。
  ///
  /// 换样式时新上屏先挂、旧上屏后卸（同一帧内），所以按「谁认领」记，
  /// 旧上屏卸载只撤自己的认领，不会把新上屏的状态抹掉。
  bool get staticLyrics => _claimant != null;

  void claimStatic(Object owner) {
    if (identical(_claimant, owner)) return;
    _claimant = owner;
    notifyListeners();
  }

  void releaseStatic(Object owner) {
    if (!identical(_claimant, owner)) return;
    _claimant = null;
    notifyListeners();
  }

  int _pages = 0;
  int _direction = 0;

  /// 下屏翻页请求的累计次数，每次变化是一页。
  int get pages => _pages;

  /// 最近一次翻页的方向：-1 向上（往前），1 向下（往后）。
  int get direction => _direction;

  void page(int direction) {
    _direction = direction;
    _pages++;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _claimant = null;
    _pages = 0;
    _direction = 0;
    notifyListeners();
  }
}
