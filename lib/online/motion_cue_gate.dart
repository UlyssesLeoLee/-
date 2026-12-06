/// Audio is emitted only for server-confirmed position/facing deltas.
class MotionCueGate {
  int _lastStepAt=-100000;
  bool confirmedStep({
    required bool fighting,required bool moving,
    required double oldX,required double oldY,
    required double x,required double y,required int nowMs,
  }){
    if(!fighting||!moving)return false;
    final dx=x-oldX,dy=y-oldY;
    if(dx*dx+dy*dy<.0025)return false;
    if(nowMs-_lastStepAt<400)return false;
    _lastStepAt=nowMs;
    return true;
  }
  bool confirmedTurn({required bool fighting,
     required double previous,required double current}){
    return fighting&&(current-previous).abs()>.03;
  }
}
