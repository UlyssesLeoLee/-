import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../audio/game_audio.dart';
import 'error_feedback_policy.dart';
import 'motion_cue_gate.dart';

/// Thin online renderer: authority remains on the Rust server.
class OnlineBattleScreen extends StatefulWidget {
  const OnlineBattleScreen({super.key});
  @override
  State<OnlineBattleScreen> createState() => _OnlineBattleScreenState();
}
class _OnlineBattleScreenState extends State<OnlineBattleScreen> {
  final address = TextEditingController(text: 'ws://127.0.0.1:3000/ws');
  final room = TextEditingController(text: 'echo-room');
  final nickname = TextEditingController(text: '回声玩家');
  final GameAudio audio = GameAudio();
  WebSocketChannel? socket;
  StreamSubscription<dynamic>? subscription;
  String hero = 'lyra', notice = '填写房间信息后进入联机对战';
  int guideStep = 0;
  String team = '', token = '';
  bool connected = false, connecting = false, prepared = false;
  bool audioError = false;
  int sequence = 0;
  final PriorityCueEpoch cueEpoch=PriorityCueEpoch();
  final Map<int,DateTime> scanStarted = {};
  List<Map<String,dynamic>> focusCandidates = [];
  int focusIndex = -1;
  DateTime? focusAt;
  final Map<String,DateTime> lastAnnouncement = {};
  final ErrorFeedbackPolicy errorPolicy=ErrorFeedbackPolicy();
  final MotionCueGate motionCue=MotionCueGate();
  Timer? moveTimer;
  String moving = '';
  Map<String,dynamic>? frame;
  @override
  void dispose() {
    cueEpoch.interrupt();
    moveTimer?.cancel();
    unawaited(subscription?.cancel() ?? Future<void>.value());
    unawaited(socket?.sink.close() ?? Future<void>.value());
    unawaited(audio.dispose());
    address.dispose(); room.dispose(); nickname.dispose();
    super.dispose();
  }
  Map<String,dynamic>? map(dynamic v) => v is Map ? Map<String,dynamic>.from(v) : null;
  List<Map<String,dynamic>> maps(dynamic v) => v is List
    ? v.whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList() : [];
  void report(String message, {bool urgent=false}) {
    if(!mounted)return;
    setState(()=>notice=message);
    if(urgent){
      // A death, base attack, or user-requested urgent message outranks
      // pending sonar speech and low-priority ambient echoes.
      cueEpoch.interrupt();
      HapticFeedback.heavyImpact();
      unawaited(audio.speak(message,interrupt:true));
    }
  }
  Future<void> joinRoom() async {
    if(connecting)return;
    final uri = Uri.tryParse(address.text.trim());
    if(uri==null || !['ws','wss'].contains(uri.scheme) || uri.host.isEmpty) {
      report('服务器地址需要使用 ws:// 或 wss://'); return;
    }
    if(!RegExp(r'^[A-Za-z0-9_-]{3,28}$').hasMatch(room.text.trim())){
      report('房间号需要3至28位字母、数字或下划线');return;
    }
    setState((){connecting=true;audioError=false;});
    try {if(!audio.ready) await audio.initialize();}
    catch(_){audioError=true;}
    try {
      await subscription?.cancel();
      await socket?.sink.close();
      final channel=WebSocketChannel.connect(uri);
      await channel.ready.timeout(const Duration(seconds:10));
      if(!mounted){await channel.sink.close();return;}
      socket=channel;
      subscription=channel.stream.listen(receive,
        onDone:()=>lost('连接断开，点击重新加入可恢复席位'),
        onError:(Object e)=>lost('连接断开：'+e.toString()),
        cancelOnError:true);
      channel.sink.add(jsonEncode({
        'type':'join','room':room.text.trim(),
        'name':nickname.text.trim(),'hero':hero,
        'resume_token':token.isEmpty?null:token,
      }));
      setState(()=>connecting=false);
      report(audioError?'网络已连通，但音频初始化失败，请检查设备声音。':'等待服务器分配席位');
    }catch(e){
      if(!mounted)return;
      setState(()=>connecting=false);
      report('连接失败：'+e.toString());
    }
  }
  void lost(String text){
    if(!mounted)return;
    stopMovement();
    focusCandidates=[];focusIndex=-1;focusAt=null;
    setState((){connected=false;prepared=false;connecting=false;});
    report(text,urgent:true);
  }
  void stopMovement({bool announce=false}){
    moveTimer?.cancel();
    moveTimer=null;
    final stopped=moving.isNotEmpty;
    moving='';
    if(mounted)setState((){});
    if(announce&&stopped)report('移动已停止',urgent:true);
  }
  void toggleMovement(String direction,double forward,double strafe){
    if(frame?['phase']!='fighting'){
      report('对局尚未开始，先等待双方准备',urgent:true);return;
    }
    if(((map(frame?['me'])?['hp'] as num?)?.toInt()??0)<=0){
      report('英雄已经阵亡，请等待复活',urgent:true);return;
    }
    if(moving==direction){stopMovement(announce:true);return;}
    stopMovement();
    moving=direction;
    setState((){});
    send('move',{'forward':forward,'strafe':strafe});
    HapticFeedback.selectionClick();
    unawaited(audio.speak('持续'+direction+'，再按一次停止',interrupt:true));
    moveTimer=Timer.periodic(const Duration(milliseconds:120),(_){
      if(!mounted||!connected||frame?['phase']!='fighting' ||
          ((map(frame?['me'])?['hp'] as num?)?.toInt()??0)<=0){
        stopMovement();return;
      }
      send('move',{'forward':forward,'strafe':strafe});
    });
  }
  void receive(dynamic incoming){
    if(incoming is! String)return;
    Map<String,dynamic> packet;
    try{packet=Map<String,dynamic>.from(jsonDecode(incoming) as Map);}
    catch(_){return;}
    if(!mounted)return;
    switch(packet['type']){
      case 'welcome':
        setState((){
          connected=true;connecting=false;
          team=(packet['team']??'').toString();
          room.text=(packet['room']??room.text).toString();
          token=(packet['resume_token']??'').toString();
          final last=(packet['last_seq'] as num?)?.toInt()??0;
          if(last>sequence)sequence=last;
        });
        audio.play('ui_confirm');
        report('进入房间成功，'+(team=='blue'?'蓝队':'红队')+
          (room.text.startsWith('practice-')?'，五名AI已补位':'')+
          '，请按准备',urgent:true);
      case 'frame':
        final data=map(packet['data']);if(data==null)return;
        final old=frame?['phase'];
        final previousMe=map(frame?['me']);
        final currentMe=map(data['me']);
        final previousPos=map(previousMe?['pos']);
        final currentPos=map(currentMe?['pos']);
        final active=old=='fighting'&&data['phase']=='fighting'&&
          ((previousMe?['hp'] as num?)?.toInt()??0)>0 &&
          ((currentMe?['hp'] as num?)?.toInt()??0)>0;
        if(previousPos!=null&&currentPos!=null){
          double number(Map<String,dynamic> m,String k)=>
              (m[k] as num?)?.toDouble()??0.0;
          if(motionCue.confirmedStep(
            fighting:active,moving:moving.isNotEmpty,
            oldX:number(previousPos,'x'),oldY:number(previousPos,'y'),
            x:number(currentPos,'x'),y:number(currentPos,'y'),
            nowMs:DateTime.now().millisecondsSinceEpoch)){
            audio.play('step',gain:.45);
          }
        }
        if(previousMe!=null&&currentMe!=null&&
            motionCue.confirmedTurn(fighting:active,
              previous:(previousMe['facing'] as num?)?.toDouble()??0,
              current:(currentMe['facing'] as num?)?.toDouble()??0)){
          audio.play('turn',gain:.7);
        }
        setState(()=>frame=data);
        if(data['phase']!='fighting' ||
            ((map(data['me'])?['hp'] as num?)?.toInt()??0)<=0) {
          if(moving.isNotEmpty)stopMovement();
        }
        if(old!='fighting'&&data['phase']=='fighting'){
          audio.play('match_start');
          report('比赛开始，保护己方基地，摧毁敌方基地',urgent:true);
        }
        if(old!='finished'&&data['phase']=='finished'){
          final win=data['winner']==team;
          final me=map(data['me']);
          final score='，个人击杀'+(me?['kills']??0).toString()+
              '，死亡'+(me?['deaths']??0).toString();
          final reason=(data['finish_reason']??'core').toString();
          final ending=reason=='forfeit'?
            (win?'胜利，对方全队超时断线':'失败，我方全队超时断线'):
            reason=='timeout'?
              (data['winner']==null?'规定时间结束，平局':
                (win?'计时结束，基地生命领先获胜':'计时结束，基地生命落后失败')):
              (data['winner']==null?'双方平局':
                (win?'胜利！敌方基地被摧毁':'比赛结束，我方落败'));
          report(ending+score,urgent:true);
        }
      case 'event':
        final ev=map(packet['data']);if(ev==null)return;
        final cue=(ev['cue']??'').toString();
        audio.play(cue);
        final priority=(ev['priority'] as num?)?.toInt()??2;
        if(priority<=1){
          final message=(ev['text']??'').toString();
          report(message,urgent:priority==0);
          if(priority==1){
            final now=DateTime.now();
            final previous=lastAnnouncement[cue];
            if(previous==null||now.difference(previous).inSeconds>=2){
              lastAnnouncement[cue]=now;
              final scan=cueEpoch.current;
              Future.delayed(const Duration(milliseconds:350),(){
                if(mounted&&cueEpoch.valid(scan)){
                  unawaited(audio.speak(message));
                }
              });
            }
          }
        }
      case 'echoes':
        playEchoes(maps(packet['returns']),scanSeq:(packet['seq'] as num?)?.toInt());
      case 'error':
        final error=(packet['message']??'未知服务器错误').toString();
        if(error.contains('障碍')&&moving.isNotEmpty) {
          stopMovement();
        }
        final now=DateTime.now().millisecondsSinceEpoch;
        if(!errorPolicy.shouldNotify(error,now))return;
        audio.play(error.contains('冷却')?'cooldown':'blocked');
        final speak=errorPolicy.shouldSpeak(error);
        if(speak)HapticFeedback.mediumImpact();
        report(error,urgent:speak);

    }
  }
  void playEchoes(List<Map<String,dynamic>> echoes,{int? scanSeq}){
    final epoch=cueEpoch.beginSonar();
    // Only the server's delivered sonar contacts can enter the focus list.
    focusCandidates=echoes.where((e){
      // The echo was actually delivered; enemy affiliation comes from the
      // authoritative echo, not a frame that may be up to 200ms older.
      return e['target_id'] is num && e['team'] is String &&
          e['team']!=team;
    }).toList();
    focusIndex=-1;focusAt=DateTime.now();
    audio.cancelSpeech();
    final started=scanSeq==null?null:scanStarted.remove(scanSeq);
    final elapsed=started==null?0:DateTime.now().difference(started).inMilliseconds;
    if(started==null)audio.play('pulse');
    final spoken=<String>[];
    for(final e in echoes){
      final kind=(e['kind']??'').toString();
      final distance=(e['distance'] as num?)?.toDouble()??0;
      final bearing=(e['angle'] as num?)?.toDouble()??0;
      final delay=(e['delay_ms'] as num?)?.toInt()??0;
      final direction=bearing< -math.pi/6?'左前方':bearing>math.pi/6?'右前方':'正前方';
      spoken.add(direction+(e['label']??kind).toString()+
        ' '+distance.toStringAsFixed(1)+'米');
      Future.delayed(Duration(milliseconds:(delay-elapsed).clamp(0,1500)),(){
        if(!mounted||!cueEpoch.valid(epoch))return;
        audio.play(kind,pan:math.sin(bearing)*.9,
          gain:(.95-distance*.065).clamp(.22,1.0));
      });
    }
    if(echoes.isEmpty)audio.play('scan_empty');
    final text=echoes.isEmpty?'前方未发现回声':'声波反馈：'+spoken.take(5).join('；');
    report(text);
    Future.delayed(const Duration(milliseconds:1250),(){
      if(mounted&&cueEpoch.valid(epoch))unawaited(audio.speak(text));
    });
  }
  void selectTarget(){
    final now=DateTime.now();
    if(focusCandidates.isEmpty){
      report('本次声波没有可锁定的敌方单位，请改变方向再次探测',urgent:true);
      return;
    }
    if(focusAt==null||now.difference(focusAt!).inMilliseconds>3500){
      focusCandidates=[];focusIndex=-1;
      report('声波目标已过期，请重新扫描',urgent:true);
      return;
    }
    focusIndex=(focusIndex+1)%focusCandidates.length;
    final unit=focusCandidates[focusIndex];
    final bearing=(unit['angle'] as num?)?.toDouble()??0;
    final dist=(unit['distance'] as num?)?.toDouble()??0;
    final direction=bearing< -math.pi/6?'左前方':
      bearing>math.pi/6?'右前方':'正前方';
    audio.play('focus');
    report('锁定目标 '+(unit['label']??'单位').toString()+
      '，'+direction+'，'+dist.toStringAsFixed(1)+'米',urgent:true);
  }
  void attackFocused(){
    if(focusIndex>=0&&focusIndex<focusCandidates.length&&
      focusAt!=null&&DateTime.now().difference(focusAt!).inMilliseconds<=3500){
      send('attack',{'target_id':focusCandidates[focusIndex]['target_id']});
    }else{send('attack');}
  }
  void buyItem(String kind){send('buy',{'kind':kind});}
  static const tacticalCalls=<String,String>{
    'help':'请求支援当前位置',
    'day':'集中推进日线',
    'moon':'集中推进月线',
    'altar':'集结中央回声祭坛',
    'defend':'保护我方基地及防御塔',
  };
  void tacticalPing(String call){
    send('ping',{'call':call});
    audio.play('team_ping');
  }
  void openTacticalPanel(){
    stopMovement();
    showModalBottomSheet<void>(
      context:context,
      builder:(ctx)=>SafeArea(child:Column(
        mainAxisSize:MainAxisSize.min,
        children:[
          const ListTile(title:Text('团队战术信号'),
            subtitle:Text('只能向己方队友发送预设战术指令，每两秒一次')),
          for(final entry in tacticalCalls.entries)
            ListTile(
              title:Text(entry.value),
              leading:const Icon(Icons.campaign),
              onTap:(){
                Navigator.pop(ctx);
                tacticalPing(entry.key);
              },
            ),
        ],
      )),
    );
  }
  String itemLabel(String kind){
    final me=map(frame?['me']);
    final label=kind=='blade'?'战弦':kind=='armor'?'护甲':'棱镜';
    final price=kind=='blade'?60:kind=='armor'?70:80;
    final rank=kind=='blade'
      ?(((me?['bonus'] as num?)?.toInt()??0)~/6)
      :kind=='armor'?((me?['armor_rank'] as num?)?.toInt()??0)
      :((me?['sonar_rank'] as num?)?.toInt()??0);
    return '$label $rank/3 · ${price}金币';
  }
  void send(String type,[Map<String,dynamic> params=const {}]){
    if(!connected || socket==null){report('尚未进入联机房间');return;}
    if(type!='ready'&&frame?['phase']!='fighting'){
      report('对战还未开始，请先等待玩家准备',urgent:true);return;
    }
    if(type=='scan'){
      final cooling=(frame?['scan_cooldown'] as num?)?.toDouble()??0;
      if(cooling>.15){
        report('声波还需冷却'+cooling.toStringAsFixed(1)+'秒',urgent:true);
        return;
      }
    }
    final next=++sequence;
    if(type=='scan'){
      focusCandidates=[];focusIndex=-1;
      scanStarted[next]=DateTime.now();
      if(scanStarted.length>8)scanStarted.remove(scanStarted.keys.first);
      audio.cancelSpeech();
      audio.play('pulse');
      HapticFeedback.selectionClick();
    }
    try{
      socket!.sink.add(jsonEncode({'type':type,'seq':next,...params}));
    }catch(_){lost('网络操作发送失败');}
  }
  String cooldownHint(int slot){
    final list=frame?['cooldowns'];
    if(list is! List||list.length<slot)return '冷却状态未知';
    final seconds=(list[slot-1] as num?)?.toDouble()??0;
    return seconds<=.05?'已就绪':
      '冷却还剩'+seconds.toStringAsFixed(1)+'秒';
  }
  String get cooldownSummary {
    final scan=(frame?['scan_cooldown'] as num?)?.toDouble()??0;
    final attack=(frame?['attack_cooldown'] as num?)?.toDouble()??0;
    return '。扫描'+(scan<=.05?'已就绪':'冷却'+scan.toStringAsFixed(1)+'秒')+
      '；普攻'+(attack<=.05?'已就绪':'冷却'+attack.toStringAsFixed(1)+'秒')+
      '；技能一'+cooldownHint(1)+'；技能二'+cooldownHint(2)+
      '；终极技能'+cooldownHint(3);
  }
  String get summary {
    final me=map(frame?['me']);
    if(me==null)return '等待首份战场数据';
    return '生命 '+(me['hp']??0).toString()+'/'+(me['max_hp']??0).toString()+
      '，等级'+(me['level']??1).toString()+'，金币'+(me['gold']??0).toString()+
      '。房间在线 '+(frame?['players_connected']??0).toString()+
      '，已准备 '+(frame?['ready_count']??0).toString()+'/'+
      (frame?['required_players']??2).toString()+
      '。装备 战弦'+(me['bonus']??0).toString()+
      '点，护甲'+(me['armor_rank']??0).toString()+'级，棱镜'+
      (me['sonar_rank']??0).toString()+'级'+
      '。状态 '+(frame?['phase']??'waiting').toString()+
      (frame?['phase']=='fighting'?cooldownSummary:'');
  }
  void statusReport(){
    report(summary+'。已知敌人'+maps(frame?['enemies']).length.toString()+
      '名，队友'+maps(frame?['allies']).length.toString()+'名。祭坛进度'+
      ((((frame?['altar_progress'] as num?)?.toDouble()??0)*100).round()).toString()+'%。',
      urgent:true);
  }
  /// Uses only the already-filtered server frame: no hidden positions.
  Future<void> openAudioLab() async {
    stopMovement();
    try {if(!audio.ready)await audio.initialize();}
    catch(_){report('声音引擎未初始化，无法打开声音图鉴',urgent:true);return;}
    if(!mounted)return;
    showModalBottomSheet<void>(
      context:context,isScrollControlled:true,
      builder:(context)=>StatefulBuilder(
        builder:(ctx,update)=>SafeArea(child:SizedBox(
          height:MediaQuery.sizeOf(ctx).height*.82,
          child:Column(children:[
            const Padding(padding:EdgeInsets.all(12),
              child:Text('声音与无障碍偏好',style:TextStyle(
                fontSize:18,fontWeight:FontWeight.bold))),
            const Text('战斗音效音量'),
            Semantics(label:'战斗音效音量',
              child:Slider(value:audio.masterVolume,min:0.1,max:1,
                divisions:9,onChanged:(v){
                  update(()=>audio.masterVolume=v);
                  if(mounted)setState((){});
                })),
            const Text('游戏播报速度'),
            Semantics(label:'游戏语音播报速度',
              child:Slider(value:audio.speechRate,min:.25,max:.75,
                divisions:10,onChanged:(v){
                  update(()=>audio.speechRate=v);
                  unawaited(audio.changeSpeechRate(v));
                })),
            SwitchListTile(
              value:audio.speechEnabled,
              title:const Text('启用游戏语音提示'),
              subtitle:const Text('系统 TalkBack 或 VoiceOver 可以同时使用'),
              onChanged:(v){
                update(()=>audio.speechEnabled=v);
                if(mounted)setState((){});
              },
            ),
            const Padding(padding:EdgeInsets.all(8),
              child:Text('声音图鉴：按名称逐个试听所有原创声纹')),
            Expanded(child:ListView.builder(
              itemCount:audio.cueList.length,
              itemBuilder:(ctx,index){
                final entry=audio.cueList[index];
                final id=(entry['id']??'').toString();
                return ListTile(
                  title:Text((entry['description']??id).toString()),
                  subtitle:Text(id),
                  trailing:const Icon(Icons.play_arrow),
                  onTap:()=>audio.play(id),
                );
              },
            )),
            TextButton(onPressed:()=>Navigator.pop(ctx),
              child:const Text('关闭音频设置')),
          ]),
        )),
      ),
    );
  }
  void spatialReport(){
    final me=map(frame?['me']);final p=map(me?['pos']);
    if(me==null||p==null){report('战场信息未就绪',urgent:true);return;}
    final x=(p['x'] as num?)?.toDouble()??0;
    final y=(p['y'] as num?)?.toDouble()??0;
    final heading=(me['facing'] as num?)?.toDouble()??0;
    final terms=<String>[];
    void describe(String name,Map<String,dynamic>? place,{String? freshness}){
      if(place==null)return;
      final dx=((place['x'] as num?)?.toDouble()??0)-x;
      final dy=((place['y'] as num?)?.toDouble()??0)-y;
      final distance=math.sqrt(dx*dx+dy*dy);
      final relative=math.atan2(math.sin(math.atan2(dy,dx)-heading),
                               math.cos(math.atan2(dy,dx)-heading));
      final direction=relative.abs()>2.6?'身后':
        relative< -0.45?'左前方':relative>0.45?'右前方':'正前方';
      terms.add(name+'，'+direction+'，'+distance.toStringAsFixed(1)+'米'+
        (freshness==null?'':'，'+freshness));
    }
    describe('回声祭坛',map(frame?['altar']));
    for(final ally in maps(frame?['allies']).take(2)){
      describe('队友'+(ally['name']??'').toString(),map(ally['pos']));
    }
    final now=(frame?['tick'] as num?)?.toInt()??0;
    for(final foe in maps(frame?['enemies']).take(3)){
      final t=(foe['seen_at'] as num?)?.toInt()??0;
      final age=(math.max(0,now-t)/20).toStringAsFixed(1);
      describe('已侦察敌人'+(foe['name']??'').toString(),map(foe['pos']),
        freshness:age+'秒前的最后位置，不代表当前位置');
    }
    report(terms.isEmpty?'附近没有可识别的导航目标，请先扫描':
      terms.join('；'),urgent:true);
  }
  static const _guideText=<String>[
    '第一课：这是听觉优先的双路 MOBA。敌我位置不靠屏幕地图猜测，先按声波扫描，再根据方位和距离判断目标。',
    '第二课：点击前进、后退或左右移动会开始持续移动，再次点击相同方向或按停止移动即可停下。转向每次三十度。',
    '第三课：声波在前方一百二十度探测九米。升级棱镜最多可增加三米探测距离，但仍不能穿墙。扫描后按切换锁定目标选择攻击对象。',
    '第四课：技能一是角色专属攻击或治疗，技能二回复生命，技能三是终极技。技能有冷却。普通攻击必须先发现目标，或与敌人发生近距离接触。',
    '第五课：与队友推动日线和月线兵线。附近友方击杀小兵也会提供协同成长。在基地购买战弦、护甲或棱镜。先摧毁敌塔再攻击敌方基地。可随时查询战况与空间导航。',
  ];
  Future<void> guide() async {
    if(!audio.ready) {
      try{await audio.initialize();}
      catch(_){report('语音功能初始化失败，教程文字仍可使用');}
    }
    if(!mounted)return;
    final index=guideStep;
    guideStep=(guideStep+1)%_guideText.length;
    report('新手引导第'+(index+1).toString()+'课：'+_guideText[index],
      urgent:true);
  }
  String skillLabel(int slot){
    final role=(map(frame?['me'])?['hero']??hero).toString();
    if(slot==1)return role=='harmonia'?'治疗音律':
      role=='guardian'?'神盾穿刺':'共鸣音矢';
    if(slot==2)return role=='guardian'?'神盾坚守':'自愈防护';
    return role=='harmonia'?'团队共鸣治疗':'回声风暴';
  }
  Widget action(String label,VoidCallback onClick,{String? hint,bool prominent=false}){
    final child=prominent
      ? FilledButton(onPressed:connected?onClick:null,child:Text(label))
      : OutlinedButton(onPressed:connected?onClick:null,
          child:Text(label,textAlign:TextAlign.center,style:const TextStyle(fontSize:12)));
    return Semantics(label:label,hint:hint,button:true,child:child);
  }
  Widget joinPage()=>SingleChildScrollView(child:Padding(
    padding:const EdgeInsets.all(16),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('联机大厅 · 双线3v3',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
      const SizedBox(height:12),
      TextField(controller:address,decoration:const InputDecoration(
        border:OutlineInputBorder(),labelText:'服务器地址',
        helperText:'本机 ws://127.0.0.1:3000/ws，模拟器需使用10.0.2.2')),
      const SizedBox(height:12),
      TextField(controller:room,decoration:const InputDecoration(
        border:OutlineInputBorder(),labelText:'房间号')),
      const SizedBox(height:12),
      TextField(controller:nickname,decoration:const InputDecoration(
        border:OutlineInputBorder(),labelText:'玩家昵称')),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(
        initialValue:hero,
        decoration:const InputDecoration(border:OutlineInputBorder(),labelText:'英雄'),
        items:const [
          DropdownMenuItem(value:'lyra',child:Text('弦猎者 · 射手')),
          DropdownMenuItem(value:'guardian',child:Text('神盾 · 坦克')),
          DropdownMenuItem(value:'harmonia',child:Text('谐律 · 辅助')),
        ],
        onChanged:(v)=>setState(()=>hero=v??hero),
      ),
      const SizedBox(height:12),
      FilledButton.icon(onPressed:connecting?null:joinRoom,
        icon:const Icon(Icons.wifi),label:Text(connecting?'连接中':'加入 / 重连')),
      OutlinedButton.icon(onPressed:connecting?null:(){
        room.text='quick';joinRoom();
      },icon:const Icon(Icons.groups),
        label:const Text('快速匹配 3v3（凑齐六人再开始）')),
      OutlinedButton.icon(onPressed:connecting?null:(){
        room.text='practice';joinRoom();
      },icon:const Icon(Icons.smart_toy),
        label:const Text('单人练习 3v3（五名服务器AI补位）')),
      TextButton.icon(onPressed:guide,icon:const Icon(Icons.hearing),
        label:const Text('新手语音引导（共五课）')),
      TextButton.icon(onPressed:openAudioLab,icon:const Icon(Icons.tune),
        label:const Text('音频设置与声音图鉴')),
      Semantics(liveRegion:true,child:Text(notice)),
      if(audioError)const Text('警告：音频未正常加载，不适合进行听觉无障碍验收。',
          style:TextStyle(color:Colors.amber)),
      const SizedBox(height:8),
      const Text('此功能需要自行运行仓库中的 Rust WebSocket 服务端。公网运营前必须部署 WSS、鉴权、反滥用与隐私保护。',
        style:TextStyle(color:Colors.grey)),
    ]),
  ));
  Widget battlePage()=>Column(children:[
    Row(children:[
      Expanded(child:Text('房间 '+room.text+' / '+team+' · '+summary,
        maxLines:2,overflow:TextOverflow.ellipsis)),
      IconButton(tooltip:'播报战况',onPressed:statusReport,
        icon:const Icon(Icons.record_voice_over)),
      IconButton(tooltip:'下一条新手语音引导',onPressed:guide,
        icon:const Icon(Icons.help_outline)),
      IconButton(tooltip:'音频设置与声音图鉴',
        onPressed:openAudioLab,icon:const Icon(Icons.tune)),
      IconButton(tooltip:audio.speechEnabled?'关闭语音':'开启语音',
        onPressed:()=>setState(()=>audio.speechEnabled=!audio.speechEnabled),
        icon:Icon(audio.speechEnabled?Icons.voice_over_off:Icons.spatial_audio)),
      IconButton(tooltip:audio.muted?'开启音效':'关闭音效',
        onPressed:()=>setState(()=>audio.muted=!audio.muted),
        icon:Icon(audio.muted?Icons.volume_off:Icons.volume_up)),
      TextButton(onPressed:(){
        stopMovement();
        unawaited(socket?.sink.close());
        setState(()=>connected=false);
      },child:const Text('退出')),
    ]),
    if(!prepared && frame?['phase']=='waiting')
      FilledButton(onPressed:(){
        setState(()=>prepared=true);send('ready');
      },child:const Text('准备对战')),
    if(frame?['phase']=='finished')
      SizedBox(height:116,child:Semantics(
        label:'本局成绩排行榜',
        child:ListView.builder(
          itemCount:maps(frame?['scoreboard']).length,
          itemBuilder:(context,index){
            final p=maps(frame?['scoreboard'])[index];
            final label=(p['team']=='blue'?'蓝方 ':'红方 ')+
              (p['name']??'玩家').toString()+
              '，击杀'+(p['kills']??0).toString()+
              '，阵亡'+(p['deaths']??0).toString()+
              '，等级'+(p['level']??1).toString();
            return Semantics(label:label,child:ListTile(
              dense:true,title:Text(label,
                maxLines:1,overflow:TextOverflow.ellipsis),
              leading:const Icon(Icons.emoji_events),
            ));
          },
        ),
      )),
    Expanded(child:LayoutBuilder(builder:(context,layout){
      final arena=Semantics(label:'战术地图，敌方英雄仅显示最后一次合法探测位置',
        child:CustomPaint(painter:OnlineArenaPainter(frame),child:const SizedBox.expand()));
      if(layout.maxWidth>760){
        return Row(children:[
          SizedBox(width:205,child:SingleChildScrollView(child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            action('战况 I',statusReport),
            action('方位导航 N',spatialReport),
            action(itemLabel('blade')+' B',()=>buyItem('blade'),
              hint:'每级提高普攻伤害六点，最多三级'),
            action(itemLabel('armor'),()=>buyItem('armor'),
              hint:'每级减免百分之八受到的伤害，最多三级'),
            action(itemLabel('sonar'),()=>buyItem('sonar'),
              hint:'每级扩大声波范围一米并缩短冷却，最多三级'),
            action('团队战术指令 P',openTacticalPanel,
              hint:'选择支援、日线、月线、祭坛或防守'),
            action(moving=='前进'?'停止前进 W':'前进 W',()=>toggleMovement('前进',1,0)),
            action(moving=='后退'?'停止后退 S':'后退 S',()=>toggleMovement('后退',-1,0)),
            action(moving=='左移'?'停止左移 A':'左移 A',()=>toggleMovement('左移',0,-1)),
            action(moving=='右移'?'停止右移 D':'右移 D',()=>toggleMovement('右移',0,1)),
            action('左转 Q',()=>send('rotate',{'steps':-1})),
            action('右转 E',()=>send('rotate',{'steps':1})),
            action('停止移动',()=>stopMovement(announce:true)),
          ]))),
          Expanded(child:arena),
          SizedBox(width:185,child:SingleChildScrollView(child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            action('声波探测 Space',()=>send('scan'),
              hint:'墙体遮挡后方敌人，120度声波扇区',prominent:true),
            action('切换声波目标 F',selectTarget,
              hint:'根据最近一次回声选择合法敌人'),
            action('普攻 J',attackFocused),
            action(skillLabel(1)+' K',()=>send('skill',{'slot':1}),hint:cooldownHint(1)),
            action(skillLabel(2)+' L',()=>send('skill',{'slot':2}),hint:cooldownHint(2)),
            action(skillLabel(3)+' O',()=>send('skill',{'slot':3}),hint:cooldownHint(3)),
          ]))),
        ]);
      }
      return SingleChildScrollView(child:Column(children:[
        SizedBox(height:180,child:arena),
        Row(children:[
          Expanded(child:Column(children:[
            action(moving=='前进'?'停止前进':'前进',()=>toggleMovement('前进',1,0)),
            action(moving=='后退'?'停止后退':'后退',()=>toggleMovement('后退',-1,0)),
            action(moving=='左移'?'停止左移':'左移',()=>toggleMovement('左移',0,-1)),
            action(moving=='右移'?'停止右移':'右移',()=>toggleMovement('右移',0,1)),
            action('左转',()=>send('rotate',{'steps':-1})),
            action('右转',()=>send('rotate',{'steps':1})),
            action('停止移动',()=>stopMovement(announce:true)),
          ])),
          Expanded(child:Column(children:[
            action('声波探测',()=>send('scan'),prominent:true),
            action('切换锁定目标',selectTarget),
            action('普攻',attackFocused),
            action(skillLabel(1),()=>send('skill',{'slot':1}),hint:cooldownHint(1)),
            action(skillLabel(2),()=>send('skill',{'slot':2}),hint:cooldownHint(2)),
            action(skillLabel(3),()=>send('skill',{'slot':3}),hint:cooldownHint(3)),
            action('方位导航',spatialReport),
            action('团队战术指令',openTacticalPanel),
            action(itemLabel('blade'),()=>buyItem('blade')),
            action(itemLabel('armor'),()=>buyItem('armor')),
            action(itemLabel('sonar'),()=>buyItem('sonar')),
          ])),
        ]),
      ]));
    })),
    Semantics(liveRegion:true,child:Text(notice,
      maxLines:2,overflow:TextOverflow.ellipsis,textAlign:TextAlign.center)),
  ]);
  KeyEventResult key(FocusNode node,KeyEvent event){
    if(event is! KeyDownEvent || !connected)return KeyEventResult.ignored;
    final k=event.logicalKey;
    if(k==LogicalKeyboardKey.keyW)toggleMovement('前进',1,0);
    else if(k==LogicalKeyboardKey.keyS)toggleMovement('后退',-1,0);
    else if(k==LogicalKeyboardKey.keyA)toggleMovement('左移',0,-1);
    else if(k==LogicalKeyboardKey.keyD)toggleMovement('右移',0,1);
    else if(k==LogicalKeyboardKey.keyQ)send('rotate',{'steps':-1});
    else if(k==LogicalKeyboardKey.keyE)send('rotate',{'steps':1});
    else if(k==LogicalKeyboardKey.space)send('scan');
    else if(k==LogicalKeyboardKey.keyF)selectTarget();
    else if(k==LogicalKeyboardKey.keyJ)attackFocused();
    else if(k==LogicalKeyboardKey.keyK)send('skill',{'slot':1});
    else if(k==LogicalKeyboardKey.keyL)send('skill',{'slot':2});
    else if(k==LogicalKeyboardKey.keyO)send('skill',{'slot':3});
    else if(k==LogicalKeyboardKey.keyI)statusReport();
    else if(k==LogicalKeyboardKey.keyN)spatialReport();
    else if(k==LogicalKeyboardKey.keyB)buyItem('blade');
    else if(k==LogicalKeyboardKey.keyP)openTacticalPanel();
    else if(k==LogicalKeyboardKey.keyH)tacticalPing('help');
    else if(k==LogicalKeyboardKey.escape)stopMovement(announce:true);
    else return KeyEventResult.ignored;
    return KeyEventResult.handled;
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('共鸣战线 · 在线竞技')),
    body:SafeArea(child:Focus(autofocus:true,onKeyEvent:key,
      child:connected?battlePage():joinPage())),
  );
}

class OnlineArenaPainter extends CustomPainter {
  const OnlineArenaPainter(this.frame);
  final Map<String,dynamic>? frame;
  static Map<String,dynamic>? mapped(dynamic v)=>v is Map?Map<String,dynamic>.from(v):null;
  static List<Map<String,dynamic>> objects(dynamic v)=>v is List
    ?v.whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList():[];
  void paintUnit(Canvas canvas,Map<String,dynamic> item,Color color,
      {double radius=.27,bool enemy=false}) {
    final pos=mapped(item['pos']);if(pos==null)return;
    final x=(pos['x'] as num?)?.toDouble()??0;
    final y=(pos['y'] as num?)?.toDouble()??0;
    if(enemy){
      final diamond=Path()..moveTo(x,y-radius)..lineTo(x+radius,y)
        ..lineTo(x,y+radius)..lineTo(x-radius,y)..close();
      canvas.drawPath(diamond,Paint()..color=color);
    }else{canvas.drawCircle(Offset(x,y),radius,Paint()..color=color);}
    final hp=(item['hp'] as num?)?.toDouble()??0;
    final maxHp=(item['max_hp'] as num?)?.toDouble()??1;
    canvas.drawRect(Rect.fromLTWH(x-radius,y-radius-.2,
      2*radius*(hp/maxHp).clamp(0.0,1.0),.07),Paint()..color=const Color(0xFF95F4AD));
  }
  @override
  void paint(Canvas canvas,Size size){
    final scale=math.min(size.width/20,size.height/12);
    canvas.save();canvas.translate((size.width-20*scale)/2,(size.height-12*scale)/2);
    canvas.scale(scale);
    canvas.drawRect(const Rect.fromLTWH(0,0,20,12),
      Paint()..color=const Color(0xFF102237));
    for(final lane in [3.0,9.0]){
      canvas.drawLine(Offset(1,lane),Offset(19,lane),
        Paint()..color=const Color(0xFF406D93)..strokeWidth=.22);
    }
    for(final wall in [const Rect.fromLTRB(8.4,4,9.1,7.6),
        const Rect.fromLTRB(11.2,1.7,12.3,2.4)]){
      canvas.drawRRect(RRect.fromRectAndRadius(wall,const Radius.circular(.12)),
        Paint()..color=const Color(0xFF929FAE));
    }
    canvas.drawCircle(const Offset(10,6),.65,Paint()..color=const Color(0xFF966AC2));
    final me=mapped(frame?['me']);
    if(me!=null){
      final team=(me['team']??'blue').toString();
      for(final obj in objects(frame?['units'])){
        final friendly=obj['team']==team;
        paintUnit(canvas,obj,friendly?const Color(0xFF5FC7FF):const Color(0xFFF79A86),
          radius: obj['kind'] == 'creep' ? 0.18 : 0.37,enemy:!friendly);
      }
      for(final obj in objects(frame?['allies'])){
        paintUnit(canvas,obj,const Color(0xFF5FC7FF),radius:.37);
      }
      for(final obj in objects(frame?['enemies'])){
        final observed=(obj['seen_at'] as num?)?.toInt()??0;
        final now=(frame?['tick'] as num?)?.toInt()??0;
        paintUnit(canvas,obj,now-observed>12?
          const Color(0xFF777F89):const Color(0xFFF79A86),
          radius:.37,enemy:true);
      }
      paintUnit(canvas,me,Colors.white,radius:.47);
      final pos=mapped(me['pos']);
      if(pos!=null){
        final x=(pos['x'] as num?)?.toDouble()??0;
        final y=(pos['y'] as num?)?.toDouble()??0;
        final a=(me['facing'] as num?)?.toDouble()??0;
        canvas.drawLine(Offset(x,y),Offset(x+math.cos(a)*.9,y+math.sin(a)*.9),
          Paint()..color=Colors.white..strokeWidth=.09);
      }
    }
    canvas.restore();
  }
  @override
  bool shouldRepaint(covariant OnlineArenaPainter old)=>old.frame!=frame;
}
