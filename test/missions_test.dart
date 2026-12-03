import 'package:flutter_test/flutter_test.dart';
import 'package:echo_front/game/missions.dart';

void main(){
  test('training requires actual acoustic and gameplay milestones',(){
    final m=TrainingMissions();
    expect(m.onScan(false),false);
    expect(m.onScan(true),true);
    expect(m.index,1);
    for(var i=0;i<3;i++){expect(m.onMove(),false);}
    expect(m.onMove(),true);
    expect(m.index,2);
    expect(m.onEvent('altar_claim'),false);
    expect(m.onSuccessfulAttack(),true);
    expect(m.onEvent('altar_claim'),true);
    expect(m.onEvent('tower_down',message:'我方防御塔被摧毁'),false);
    expect(m.onEvent('tower_down',message:'敌方防御塔被摧毁'),true);
    expect(m.onEvent('victory'),true);
    expect(m.completed,true);
  });
}
