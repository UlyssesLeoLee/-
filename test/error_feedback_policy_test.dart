import 'package:flutter_test/flutter_test.dart';
import 'package:echo_front/online/error_feedback_policy.dart';

void main(){
  test('repeated wall collisions cannot flood speech or vibration',(){
    final policy=ErrorFeedbackPolicy();
    expect(policy.shouldNotify('前方障碍',10000),true);
    expect(policy.shouldNotify('前方障碍',10050),false);
    expect(policy.shouldNotify('前方障碍',11699),false);
    expect(policy.shouldNotify('前方障碍',11700),true);
  });
  test('urgent alerts supersede queued sonar and ordinary speech',(){
    final gate=PriorityCueEpoch();
    final old=gate.beginSonar();
    expect(gate.valid(old),true);
    gate.interrupt();
    expect(gate.valid(old),false);
    final next=gate.beginSonar();
    expect(gate.valid(next),true);
    expect(gate.valid(old),false);
  });
  test('economic and cooldown failures must be speakable',(){
    final policy=ErrorFeedbackPolicy();
    expect(policy.shouldSpeak('金币不足'),true);
    expect(policy.shouldSpeak('需要回到己方基地'),true);
    expect(policy.shouldSpeak('技能或操作仍在冷却'),true);
    expect(policy.shouldSpeak('重复或过期输入'),false);
  });
}
