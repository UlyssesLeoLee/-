/// Prevents speech and impact floods when movement meets a wall or
/// the player repeatedly taps a skill while it is cooling down.
/// Pure Dart; deterministic for Widget/unit tests.
class ErrorFeedbackPolicy {
  final Map<String,int> _lastByText = <String,int>{};
  bool shouldNotify(String error,int milliseconds) {
    final previous=_lastByText[error];
    if(previous!=null&&milliseconds-previous<1700)return false;
    _lastByText[error]=milliseconds;
    if(_lastByText.length>48)_lastByText.clear();
    return true;
  }
  bool shouldSpeak(String error) =>
    error.contains('障碍') || error.contains('金币') ||
    error.contains('基地') || error.contains('冷却') ||
    error.contains('房间') || error.contains('无效') ||
    error.contains('尚未') || error.contains('范围');
}
