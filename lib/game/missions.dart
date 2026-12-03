/// Deterministic six-step audio-first onboarding progression.
class TrainingMissions {
  static const List<String> stages = [
    '第一关：用声波探测键发射回声，并听出前方单位或墙体。',
    '第二关：正确移动四次。碰壁不计入训练步数。',
    '第三关：靠近敌方兵线或英雄，完成一次成功攻击或攻击技能。',
    '第四关：靠近中央回声祭坛，连续占领五秒。',
    '第五关：协同兵线摧毁敌方至少一座防御塔。',
    '最终关：攻破敌方基地核心，完成这场听觉 MOBA 训练。',
  ];
  int index=0, moves=0;
  bool get completed=>index>=stages.length;
  String get prompt=>completed?'恭喜完成全部六关听觉 MOBA 训练！':stages[index];
  bool advance(){index++;moves=0;return true;}
  bool onScan(bool hasEcho)=>index==0&&hasEcho?advance():false;
  bool onMove()=>index==1&&++moves>=4?advance():false;
  bool onSuccessfulAttack()=>index==2?advance():false;
  bool onEvent(String cue,{String message=''}){
    if(index==3&&cue=='altar_claim')return advance();
    if(index==4&&cue=='tower_down'&&message.contains('敌方'))return advance();
    if(index==5&&cue=='victory')return advance();
    return false;
  }
}
