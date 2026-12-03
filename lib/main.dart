import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'audio/game_audio.dart';
import 'game/missions.dart';
import 'online/online_battle.dart';
import 'game/geometry.dart';
import 'game/world.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight,
  ]);
  runApp(const EchoFrontApp());
}

class EchoFrontApp extends StatelessWidget {
  const EchoFrontApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '共鸣战线 · ECHO FRONT',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF091321),
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF64C9FF), brightness: Brightness.dark),
    ),
    home: const BattleScreen(),
  );
}

class BattleScreen extends StatefulWidget {
  const BattleScreen({super.key});
  @override
  State<BattleScreen> createState() => _BattleScreenState();
}

class _BattleScreenState extends State<BattleScreen> {
  GameWorld world = GameWorld();
  TrainingMissions missions=TrainingMissions();
  final GameAudio sound = GameAudio();
  Timer? ticker;
  bool started = false, preparing = false, audioFailed = false;
  int scanEpoch = 0;
  double lastScanTime = -999;
  String notice = '点击“开始训练”，体验双线 MOBA 与声波遮挡。';
  final List<String> history = [];
  final Set<String> knownEnemies = {};
  final List<String> selectableTargets=[];
  int selectedTarget=-1;
  final Map<String, double> seenAt = {};

  @override
  void initState() {
    super.initState();
    ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || !started || world.finished) return;
      world.tick(.1);
      final expired = seenAt.entries.where(
          (e) => world.time - e.value > 3.5).map((e) => e.key).toList();
      for (final key in expired) {
        knownEnemies.remove(key);
        selectableTargets.remove(key);
        if(selectedTarget>=selectableTargets.length)selectedTarget=-1;
        seenAt.remove(key);
      }
      final events = world.drainEvents();
      setState(() {});
      for (final event in events) { _event(event); }
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    scanEpoch++;
    unawaited(sound.dispose());
    super.dispose();
  }

  void _missionCompletedStage(){
    sound.play('levelup');
    _note(missions.prompt,speech:true);
  }
  void _event(GameEvent event) {
    sound.play(event.cue);
    if(missions.onEvent(event.cue,message:event.message))_missionCompletedStage();
    if (event.priority <= 1) {
      _note(event.message, speech: event.priority == 0);
      if (event.priority == 0) HapticFeedback.heavyImpact();
    }
  }

  void _note(String value, {bool speech = false}) {
    if (!mounted) return;
    setState(() {
      notice = value;
      history.insert(0, value);
      if (history.length > 6) history.removeLast();
    });
    if (speech) unawaited(sound.speak(value, interrupt: true));
  }

  Future<void> _start() async {
    if (preparing) return;
    if (started) return;
    setState(() { preparing = true; audioFailed = false; });
    try {
      await sound.initialize();
    } catch (_) {
      audioFailed = true;
    }
    if (!mounted) return;
    setState(() { preparing = false; started = true; });
    sound.play('match_start');
    _note(audioFailed
      ? '声音初始化失败。可以操作，但请检查设备音频设置再进行听觉测试。'
      : '训练开始。日线在上，月线在下；你位于月线。按扫描键发送声波。',
      speech: true);
  }

  void _reset() {
    scanEpoch++;
    sound.cancelSpeech();
    setState(() {
      world = GameWorld();
      missions=TrainingMissions();
      lastScanTime = -999;
      knownEnemies.clear();
      selectableTargets.clear();selectedTarget=-1;
      seenAt.clear();
      history.clear();
      started = false;
      notice = '战场已重置。点击开始训练。';
    });
    sound.play('ui_confirm');
  }

  void _move(int forward, int strafe) {
    if (!started || world.finished) return;
    final result = world.move(forward, strafe);
    if (result != null) {
      _event(result);
      _note(result.message);
      HapticFeedback.mediumImpact();
    } else {
      sound.play('step', gain: .28);
      if(missions.onMove())_missionCompletedStage();
      setState(() {});
    }
  }

  void _turn(int direction) {
    if (!started || world.finished) return;
    world.rotate(direction);
    sound.play('turn', gain: .35);
    HapticFeedback.selectionClick();
    setState(() {});
  }

  void _scan() {
    if (!started || !world.playerAlive || world.finished) return;
    if (world.time - lastScanTime < 2.4) {
      sound.play('cooldown');
      _note('声波冷却中，稍后可以再次扫描。');
      return;
    }
    lastScanTime = world.time;
    final echoes = world.scan();
    final current = ++scanEpoch;
    sound.cancelSpeech();
    sound.play('pulse');
    HapticFeedback.lightImpact();
    selectableTargets.clear();selectedTarget=-1;
    for (final hit in echoes) {
      if (hit.kind != 'wall') {
        knownEnemies.add(hit.id);
        seenAt[hit.id] = world.time;
        if(world.actors.any((a)=>a.id==hit.id&&
            a.side==Side.red&&a.alive)){
          selectableTargets.add(hit.id);
        }
      }
      Future.delayed(Duration(milliseconds: hit.delayMs), () {
        if (!mounted || current != scanEpoch || !started) return;
        sound.play(hit.kind, pan: math.sin(hit.angle) * .9,
          gain: (1 - hit.distance * .065).clamp(.28, .95).toDouble());
      });
    }
    if (echoes.isEmpty) sound.play('scan_empty');
    final message = echoes.isEmpty
      ? '前方没有获得直接回声'
      : '回声：' + echoes.take(6).map((h) => h.speech).join('；');
    _note(message);
    if(missions.onScan(echoes.isNotEmpty))_missionCompletedStage();
    Future.delayed(const Duration(milliseconds: 1150), () {
      if (mounted && current == scanEpoch) {
        unawaited(sound.speak(message));
      }
    });
    setState(() {});
  }

  void _focusTarget(){
    selectableTargets.removeWhere((id)=>!knownEnemies.contains(id)||
        !world.actors.any((a)=>a.id==id&&a.alive));
    if(selectableTargets.isEmpty){
      _note('还没有可锁定的敌方目标，请主动声波探测。',speech:true);
      return;
    }
    selectedTarget=(selectedTarget+1)%selectableTargets.length;
    final id=selectableTargets[selectedTarget];
    final actor=world.actors.firstWhere((a)=>a.id==id);
    final delta=actor.pos-world.player.pos;
    final heading=math.atan2(delta.y,delta.x)-world.heading;
    final relative=math.atan2(math.sin(heading),math.cos(heading));
    final direction=relative< -math.pi/6?'左前方':
      relative>math.pi/6?'右前方':'正前方';
    sound.play('focus');
    _note('已锁定'+actor.label+'，'+direction+'，距离'+
        delta.length.toStringAsFixed(1)+'米。',speech:true);
  }
  String? get _activeTarget=>selectedTarget>=0&&
    selectedTarget<selectableTargets.length?
    selectableTargets[selectedTarget]:null;
  void _attack() {
    if (!started || world.finished) return;
    final result = world.attack(known:knownEnemies,targetId:_activeTarget);
    for (final event in result.events) { _event(event); }
    for (final event in world.drainEvents()) { _event(event); }
    _note(result.reason);
    if(result.succeeded&&missions.onSuccessfulAttack())_missionCompletedStage();
    if (!result.succeeded) sound.play('miss');
    setState(() {});
  }

  void _skill(int slot) {
    if (!started || world.finished) return;
    final result = world.cast(slot,known:knownEnemies,
        targetId:slot==1?_activeTarget:null);
    for (final event in result.events) { _event(event); }
    for (final event in world.drainEvents()) { _event(event); }
    _note(result.reason);
    if(result.succeeded&&slot!=2&&missions.onSuccessfulAttack())_missionCompletedStage();
    if (!result.succeeded) sound.play('cooldown');
    setState(() {});
  }

  void _buy() {
    if (!started || !world.playerAlive || world.finished) return;
    if (world.player.pos.x > 4.4) {
      _note('请返回己方基地附近购买装备。');
      sound.play('ui_cancel');
      return;
    }
    if (world.attackBonus >= 18) {
      _note('战弦强化已达到三次购买上限，继续推进兵线。',speech:true);
      sound.play('ui_cancel');
      return;
    }
    if (world.gold < 60) {
      _note('金币不足，购买战弦强化需要60金币。');
      sound.play('ui_cancel');
      return;
    }
    world.gold -= 60;
    world.attackBonus += 6;
    _note('战弦强化购买成功，普通攻击伤害增加6。', speech: true);
    sound.play('buy');
  }

  void _report() {
    final text = world.status +
      '。当前训练目标：'+missions.prompt+
      '。已知敌人' + knownEnemies.where((id) =>
        world.actors.any((a) => a.id == id && a.side == Side.red && a.alive)
      ).length.toString() + '个。';
    _note(text, speech: true);
    sound.play('team_ping', gain: .3);
  }


  void _readMission(){_note(missions.prompt,speech:true);}
  void _audioLab() {
    if (!sound.ready) {
      _note('请先点击开始训练以加载全部51种音效。');
      return;
    }
    showModalBottomSheet<void>(
      context: context, isScrollControlled: true,
      builder: (context) => StatefulBuilder(builder: (context, sheetSetState) =>
        SafeArea(child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .85,
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('声音图鉴 · 点击任意音效试听',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
            ),
            Semantics(label: '音效总音量',
              child: Slider(
                value: sound.masterVolume, min: 0, max: 1,
                onChanged: (volume) {
                  sheetSetState(() => sound.masterVolume = volume);
                  setState(() {});
                },
              )),
            Expanded(child: ListView.builder(
              itemCount: sound.cueList.length,
              itemBuilder: (context, index) {
                final cue = sound.cueList[index];
                final id = cue['id'] as String;
                final description = cue['description'] as String;
                return ListTile(
                  leading: const Icon(Icons.graphic_eq),
                  title: Text(description),
                  subtitle: Text(id),
                  trailing: const Icon(Icons.play_arrow),
                  onTap: () => sound.play(id),
                );
              },
            )),
            TextButton(onPressed: () => Navigator.pop(context),
                child: const Text('关闭声音图鉴')),
          ]),
        )),
      ),
    );
  }

  void _help() {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('共鸣战线 · 无障碍说明'),
      content: const SingleChildScrollView(child: Text(
        '目标：击毁敌方至少一座防御塔，突破敌方基地。\n\n'
        '双线：日线在地图上方，月线在下方。每16秒双方刷新小兵。\n\n'
        '扫描：按声波探测键，方向和距离通过回声延迟、左右声像及音色表达。墙体遮挡敌方单位，不能穿墙透视。\n\n'
        '移动：前进、后退、平移；左转、右转调整探测方向。\n\n'
        '技能一：穿透音矢，无遮挡目标、5米射程，4秒冷却。\n'
        '技能二：谐振护盾，恢复35生命，10秒冷却。\n'
        '技能三：回声风暴，范围伤害，18秒冷却。\n\n'
        '祭坛：中央区域持续站立5秒可获得40秒兵线强化；敌方英雄附近会阻止占领。\n\n'
        '装备：回基地并积累60金币，可购买战弦强化，每次加6伤害，最多购买三次。\n\n'
        '键盘：W/S前后，A/D平移，Q/E旋转，空格扫描，J普通攻击，K/L/O三个技能，I战况，B装备。\n\n'
        '读屏：使用系统标准焦点导航和双击激活按钮；不要关闭TalkBack/VoiceOver。'
      )),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx),
          child: const Text('关闭说明'))],
    ));
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyW) _move(1, 0);
    else if (key == LogicalKeyboardKey.keyS) _move(-1, 0);
    else if (key == LogicalKeyboardKey.keyA) _move(0, -1);
    else if (key == LogicalKeyboardKey.keyD) _move(0, 1);
    else if (key == LogicalKeyboardKey.keyQ) _turn(-1);
    else if (key == LogicalKeyboardKey.keyE) _turn(1);
    else if (key == LogicalKeyboardKey.space) _scan();
    else if (key == LogicalKeyboardKey.keyF) _focusTarget();
    else if (key == LogicalKeyboardKey.keyJ) _attack();
    else if (key == LogicalKeyboardKey.keyK) _skill(1);
    else if (key == LogicalKeyboardKey.keyL) _skill(2);
    else if (key == LogicalKeyboardKey.keyO) _skill(3);
    else if (key == LogicalKeyboardKey.keyI) _report();
    else if (key == LogicalKeyboardKey.keyB) _buy();
    else return KeyEventResult.ignored;
    return KeyEventResult.handled;
  }

  Widget _button(String label, IconData icon, VoidCallback action,
      {String? hint, bool primary = false}) {
    return Semantics(
      button: true, label: label, hint: hint,
      child: primary
          ? FilledButton.icon(onPressed: action, icon: Icon(icon, size: 18),
              label: Text(label, textAlign: TextAlign.center))
          : OutlinedButton.icon(onPressed: action, icon: Icon(icon, size: 17),
              label: Text(label, textAlign: TextAlign.center)),
    );
  }

  Widget _navigation() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('移动与朝向', style: TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      _button('前进 W', Icons.arrow_upward, () => _move(1, 0)),
      Row(children: [
        Expanded(child: _button('左移 A', Icons.west, () => _move(0, -1))),
        const SizedBox(width: 4),
        Expanded(child: _button('右移 D', Icons.east, () => _move(0, 1))),
      ]),
      _button('后退 S', Icons.arrow_downward, () => _move(-1, 0)),
      Row(children: [
        Expanded(child: _button('左转 Q', Icons.rotate_left, () => _turn(-1))),
        const SizedBox(width: 4),
        Expanded(child: _button('右转 E', Icons.rotate_right, () => _turn(1))),
      ]),
    ],
  );

  Widget _abilities() => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('声波与技能', style: TextStyle(fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      _button('声波探测', Icons.radar, _scan,
          hint: '主动扫描120度扇形，遇墙壁将阻断后方回声', primary: true),
      _button('切换声波目标 F', Icons.center_focus_strong, _focusTarget),
      _button('普通攻击 J', Icons.my_location, _attack),
      _button('音矢 K', Icons.bolt, () => _skill(1),
          hint: '远程精准攻击，4秒冷却'),
      _button('护盾 L', Icons.shield, () => _skill(2),
          hint: '回复35生命，10秒冷却'),
      _button('风暴 O', Icons.auto_awesome, () => _skill(3),
          hint: '范围伤害，18秒冷却'),
    ],
  );

  Widget _arena() => Column(
    children: [
      Expanded(child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFF101D2D),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF315473)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: CustomPaint(
            painter: ArenaPainter(world, knownEnemies),
            child: const SizedBox.expand(),
          ),
        ),
      )),
      const SizedBox(height: 8),
      Semantics(
        liveRegion: true,
        child: Text(notice, maxLines: 2, overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w500)),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Focus(
      autofocus: true, onKeyEvent: _key,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(children: [
          Row(children: [
            const Icon(Icons.graphic_eq, color: Color(0xFF67D0FF)),
            const SizedBox(width: 6),
            const Text('共鸣战线', style: TextStyle(
                fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(width: 12),
            Expanded(child: Text(world.status,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12))),
            IconButton(
              tooltip: sound.muted ? '开启音效' : '静音',
              onPressed: () => setState(() {
                sound.muted = !sound.muted;
              }), icon: Icon(sound.muted ? Icons.volume_off : Icons.volume_up)),
            IconButton(
              tooltip: sound.speechEnabled ? '关闭游戏语音' : '开启游戏语音',
              onPressed: () => setState(() {
                sound.speechEnabled = !sound.speechEnabled;
                if (!sound.speechEnabled) sound.cancelSpeech();
              }),
              icon: Icon(sound.speechEnabled ? Icons.record_voice_over :
                  Icons.voice_over_off)),
            TextButton.icon(onPressed: () => Navigator.push(context,
                MaterialPageRoute<void>(builder: (_) => const OnlineBattleScreen())),
              icon: const Icon(Icons.people_alt), label: const Text('联机大厅')),
            IconButton(tooltip: '声音图鉴', onPressed: _audioLab,
                icon: const Icon(Icons.library_music)),
            IconButton(tooltip: '帮助', onPressed: _help,
                icon: const Icon(Icons.help_outline)),
            TextButton(onPressed: _reset, child: const Text('重置')),
          ]),
          const SizedBox(height: 7),
          if (!started) ...[
            FilledButton.icon(
              onPressed: preparing ? null : _start,
              icon: const Icon(Icons.play_arrow),
              label: Text(preparing ? '正在加载原创音频…' : '开始训练 · 开启声音')),
            const SizedBox(height: 6),
          ],
          if(started && !missions.completed) Semantics(liveRegion:true,
            label:'当前训练目标',child:Text(missions.prompt,maxLines:2)),
          if (audioFailed) const Text('音频加载失败：本次不能验证听觉可玩性',
              style: TextStyle(color: Colors.amber)),
          Expanded(child: LayoutBuilder(builder: (context, constraints) {
            final isWide = constraints.maxWidth > 680;
            if (!isWide) {
              return SingleChildScrollView(
                child: Column(children: [
                  SizedBox(height: 230, child: _arena()),
                  _navigation(), _abilities(),
                  _button('战况 I', Icons.speaker_notes, _report),
                  _button('训练目标', Icons.flag, _readMission),
                  _button('装备 B', Icons.shopping_bag, _buy),
                ]),
              );
            }
            return Row(crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 198, child: SingleChildScrollView(child:
                  Column(children: [
                    _navigation(),
                    _button('战况 I', Icons.speaker_notes, _report),
                    _button('训练目标', Icons.flag, _readMission),
                    _button('装备 B', Icons.shopping_bag, _buy),
                  ]))),
                const SizedBox(width: 10),
                Expanded(child: _arena()),
                const SizedBox(width: 10),
                SizedBox(width: 185, child: SingleChildScrollView(child:
                  _abilities())),
              ]);
          })),
        ]),
      ),
    )),
  );
}

class ArenaPainter extends CustomPainter {
  const ArenaPainter(this.world, this.known);
  final GameWorld world;
  final Set<String> known;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / GameWorld.width,
        size.height / GameWorld.height);
    final left = (size.width - GameWorld.width * scale) / 2;
    final top = (size.height - GameWorld.height * scale) / 2;
    canvas.save();
    canvas.translate(left, top);
    canvas.scale(scale);
    final background = Paint()..color = const Color(0xFF102237);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 20, 12), background);
    for (var x = 0; x <= 20; x++) {
      canvas.drawLine(Offset(x.toDouble(), 0), Offset(x.toDouble(), 12),
        Paint()..color = const Color(0xFF27405B)..strokeWidth = .025);
    }
    for (var y = 0; y <= 12; y++) {
      canvas.drawLine(Offset(0, y.toDouble()), Offset(20, y.toDouble()),
        Paint()..color = const Color(0xFF27405B)..strokeWidth = .025);
    }
    for (final lane in [3.0, 9.0]) {
      canvas.drawLine(Offset(1, lane), Offset(19, lane),
        Paint()..color = const Color(0xFF426A8E)..strokeWidth = .23);
    }
    canvas.drawCircle(const Offset(10, 6), 1.0,
        Paint()..color = const Color(0xFF644E83));
    canvas.drawCircle(const Offset(10, 6), .51,
        Paint()..color = const Color(0xFF9B7DCA));
    for (final wall in GameWorld.walls) {
      canvas.drawRRect(RRect.fromRectAndRadius(
        Rect.fromLTRB(wall.minX, wall.minY, wall.maxX, wall.maxY),
        const Radius.circular(.16)), Paint()..color = const Color(0xFF8E97A6));
    }
    final p = world.player.pos;
    final half = math.pi / 3;
    final points = [
      p,
      p + V2(math.cos(world.heading - half), math.sin(world.heading - half)) * 9,
      p + V2(math.cos(world.heading + half), math.sin(world.heading + half)) * 9,
    ];
    final path = Path()
      ..moveTo(points[0].x, points[0].y)
      ..lineTo(points[1].x, points[1].y)
      ..lineTo(points[2].x, points[2].y)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0x255CBFFC));
    for (final a in world.living) {
      if (a.side == Side.red && a.role != Role.tower &&
          a.role != Role.core && !known.contains(a.id)) continue;
      final color = a.side == Side.blue
        ? const Color(0xFF72CFFF) : const Color(0xFFF69C80);
      final r = a.role == Role.hero ? .43 :
          a.role == Role.creep ? .19 : a.role == Role.core ? .57 : .39;
      final fill = Paint()..color = color;
      if (a.side == Side.red) {
        final diamond = Path()
          ..moveTo(a.pos.x, a.pos.y - r)
          ..lineTo(a.pos.x + r, a.pos.y)
          ..lineTo(a.pos.x, a.pos.y + r)
          ..lineTo(a.pos.x - r, a.pos.y)..close();
        canvas.drawPath(diamond, fill);
      } else {
        canvas.drawCircle(Offset(a.pos.x, a.pos.y), r, fill);
      }
      final hpRatio = (a.hp / a.maxHp).clamp(0.0, 1.0).toDouble();
      canvas.drawRect(Rect.fromLTWH(a.pos.x - r, a.pos.y - r - .22,
          2 * r * hpRatio, .07),
        Paint()..color = const Color(0xFF92F6A6));
    }
    canvas.drawLine(Offset(p.x, p.y),
      Offset(p.x + math.cos(world.heading) * .9,
          p.y + math.sin(world.heading) * .9),
      Paint()..color = const Color(0xFFFFFFFF)..strokeWidth = .09);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ArenaPainter oldDelegate) => true;
}
