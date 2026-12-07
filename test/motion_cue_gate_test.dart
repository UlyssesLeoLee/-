import 'package:flutter_test/flutter_test.dart';
import 'package:echo_front/online/motion_cue_gate.dart';

void main(){
  test('successful movement produces a bounded acoustic step',(){
    final gate=MotionCueGate();
    expect(gate.confirmedStep(fighting:true,moving:true,
      oldX:1,oldY:2,x:1.65,y:2,nowMs:1000),true);
    expect(gate.confirmedStep(fighting:true,moving:true,
      oldX:1.65,oldY:2,x:1.65,y:2,nowMs:1250),false);
    expect(gate.confirmedStep(fighting:true,moving:true,
      oldX:1.65,oldY:2,x:2.3,y:2,nowMs:1250),false);
    expect(gate.confirmedStep(fighting:true,moving:true,
      oldX:2.3,oldY:2,x:2.95,y:2,nowMs:1450),true);
  });
  test('no false step in waiting phase or after stopping',(){
    final gate=MotionCueGate();
    expect(gate.confirmedStep(fighting:false,moving:true,
      oldX:1,oldY:2,x:2,y:2,nowMs:1000),false);
    expect(gate.confirmedStep(fighting:true,moving:false,
      oldX:2,oldY:2,x:5,y:2,nowMs:1000),false);
    expect(gate.confirmedTurn(fighting:true,previous:0,current:0),false);
    expect(gate.confirmedTurn(fighting:false,previous:0,current:.5),false);
    expect(gate.confirmedTurn(fighting:true,previous:0,current:.52),true);
  });
}
