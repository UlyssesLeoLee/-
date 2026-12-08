# 完整音频资源系统（V0.2）

## 音频资源统一来源
tools/audio_catalog.json 是唯一音效目录，包含52种按用途命名的声纹（id, style, freq, seconds, bus, priority, description）。tools/generate_audio.py 用 Python 标准库在 22050 Hz 单声道16-bit PCM WAV 生成52个**原创可重复**音频，并为每个文件计算SHA256、RMS与峰值生成 assets/audio/manifest.json。manifest用于Flutter音频加载。命令：python3 tools/generate_audio.py；校验：python3 tools/generate_audio.py --check。CI上传完整52音效包供人工听测。资源文件由构建生成而非无声占位。

## 混音优先级
P0：濒死、死亡、胜利、失败、基地遭攻。P1：被挡、敌人回声、关键技能、塔毁、祭坛归属。P2：普攻、兵线、UI互动、常规探索。P3：氛围；不允许压过P0-P1。现版播放器实现独立音效+总体音量与空间pan；真正的动态闪避(dub/duck)、峰值限制器、响度一致性、抢占通道是进一步混音验收工作，不能假装已经完成。

## 回声语法
墙=金属反射，敌人=扫频，队友=和弦，小兵=脉冲，塔=低钟，基地=深和声，祭坛=空灵和弦。先播主动脉冲，其后用游戏化 62ms/单位的时间返回;以 sin(相对角)*0.9 实现声像，但所有必要方位可通过文本及TTS说明。直接目标回声不可穿透墙体；服务器新增围绕墙边缘的游戏化绕射提示（indirect），只提供两米一档的粗略距离与30度一档方位，无目标ID、无阵营标记且不可锁定攻击；不宣称物理波动方程精确模拟。扫描若无命中则播空回声。已过期情报绝不继续作为可见单位展示。

## 音频资源覆盖
- 发现/空间：pulse, wall, indirect, creep, enemy, ally, tower, core, altar, scan_empty, recon_contact, recon_stale, blocked。
- 战斗：attack, hit, miss, skill_arrow, skill_shield, skill_storm, cooldown, tower_fire, tower_down, low_health, enemy_windup, danger, shield_break, heal, kill, death, respawn。
- MOBA：wave, altar_claim, altar_lost, altar_progress, gold, levelup, lane_alert, base_under_attack, team_ping, shop, buy。
- 生命周期：countdown, match_start, match_end, victory, defeat, ui_confirm, ui_cancel, focus, step, turn, ambience。

## 法务及制作
全部音频由程序合成，无外部采样、配乐或未经许可语音。需要专业混音、动作差异、独立试听、主观可辨认率与耳机/扬声器适配，才可定义商业音频“最终完成”。TTS使用设备安装的本地语音引擎，不包含配音演员录音，不保证所有语言包默认存在。

## 音频验收
1. manifest/文件数与目录一致且ID不重复；2. 单声道+16bit+22050Hz；3. 峰值在0.02–0.95区间；4. RMS大于0.001防静音；5. SHA256一致；6. 盲测中壁/兵/英雄/塔/祭坛类别识别率目标>=90%；7. 方向左中右和距离三档识别率目标>=90%，单声道模式应通过辅助提示；8. 可调节总音量与语音模式；9. iOS/Android耳机延迟实测；10. 关闭音频时明确提示听觉玩法无法验证。

音效覆盖 ≠ 所有音效都由当前离线玩法触发。52个音频已定义生成，部分专门为联机/团队信号预留；此事实在验收报告中应逐一说明。
