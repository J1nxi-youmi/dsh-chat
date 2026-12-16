// DSH「青屿 IM」双向互通 · 独立设置面板（零构建、直接运行）
//
// 在 DSH 左侧设置栏注册「青屿 IM」，分五个页签：
//   总览 / 绑定 / 消息与媒体 / 群聊与门槛 / 日志
// 仅通过 /dsh-qingyu-bridge/* 与宿主插件通信，不直接操作 DSH 内部会话。

window.__ModuleLoader__.load({
  id: 'dsh-plugin-chat',
  factory: (require) => {
    var module = { exports: {} };
    var exports = module.exports;

    const React = require('react');
    const inject = ['slots'];
    const h = React.createElement;

    const BASE = '/dsh-qingyu-bridge';
    const get = (path) =>
      fetch(BASE + path, { cache: 'no-store' })
        .then((r) => r.json())
        .catch(() => null);
    const post = (path, body) =>
      fetch(BASE + path, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify(body || {}),
      })
        .then((r) => r.json())
        .catch(() => null);

    const S = {
      wrap: {
        padding: '14px 16px 28px',
        fontSize: 13,
        lineHeight: 1.65,
        background: 'var(--dsw-alias-bg-layer-1, rgba(255,255,255,.94))',
        border: '1px solid var(--dsw-alias-border-l1, rgba(0,0,0,.08))',
        borderRadius: 12,
      },
      title: { fontSize: 15, fontWeight: 700, margin: '0 0 4px' },
      h: { fontSize: 13.5, fontWeight: 600, margin: '0 0 10px' },
      dim: { opacity: 0.64, fontSize: 12 },
      card: {
        border: '1px solid var(--dsw-alias-border-l2, rgba(0,0,0,.12))',
        borderRadius: 10,
        padding: '12px 14px',
        marginBottom: 12,
        background: 'var(--dsw-alias-bg-layer-1)',
      },
      row: {
        display: 'flex',
        gap: 12,
        alignItems: 'flex-start',
        marginBottom: 10,
        flexWrap: 'wrap',
      },
      lab: { minWidth: 185, paddingTop: 4, fontSize: 12.5, fontWeight: 500 },
      ctl: { flex: '1 1 260px', minWidth: 220 },
      hint: { opacity: 0.62, fontSize: 11.5, marginTop: 3 },
      input: {
        border: '1px solid var(--dsw-alias-border-l2, rgba(0,0,0,.18))',
        borderRadius: 6,
        padding: '5px 9px',
        background: 'transparent',
        color: 'inherit',
        fontSize: 12.5,
        width: '100%',
        boxSizing: 'border-box',
      },
      small: {
        border: '1px solid var(--dsw-alias-border-l2, rgba(0,0,0,.18))',
        borderRadius: 6,
        padding: '5px 9px',
        background: 'transparent',
        color: 'inherit',
        fontSize: 12.5,
        width: 120,
        boxSizing: 'border-box',
      },
      textarea: {
        border: '1px solid var(--dsw-alias-border-l2, rgba(0,0,0,.18))',
        borderRadius: 6,
        padding: '6px 9px',
        background: 'transparent',
        color: 'inherit',
        fontSize: 12,
        fontFamily: 'ui-monospace, Consolas, monospace',
        width: '100%',
        minHeight: 84,
        boxSizing: 'border-box',
      },
      ok: { color: 'var(--dsw-alias-state-business-primary, #0D7A78)', fontSize: 12, fontWeight: 500 },
      warn: { color: '#c0392b', fontSize: 12, fontWeight: 600 },
      btn: {
        border: '1px solid var(--dsw-alias-border-l2, rgba(0,0,0,.18))',
        borderRadius: 6,
        padding: '5px 12px',
        background: 'transparent',
        color: 'inherit',
        fontSize: 12,
        cursor: 'pointer',
      },
      btnOn: {
        border: '1px solid var(--dsw-alias-state-business-primary, #0D7A78)',
        borderRadius: 6,
        padding: '5px 12px',
        background: 'var(--dsw-alias-state-business-primary, #0D7A78)',
        color: '#fff',
        fontSize: 12,
        cursor: 'pointer',
      },
      tabBar: { display: 'flex', gap: 6, flexWrap: 'wrap', margin: '10px 0 12px' },
      stickyBar: {
        position: 'sticky',
        bottom: 0,
        marginTop: 12,
        display: 'flex',
        alignItems: 'center',
        gap: 12,
        flexWrap: 'wrap',
        padding: '9px 14px',
        borderRadius: 10,
        border: '1px solid var(--dsw-alias-border-l2, rgba(0,0,0,.16))',
        background: 'var(--dsw-alias-bg-layer-1, rgba(255,255,255,.96))',
        boxShadow: '0 -6px 18px rgba(0,0,0,.16)',
        zIndex: 5,
      },
      bindGrid: {
        display: 'grid',
        gridTemplateColumns: '150px 1fr 56px 56px 56px 46px',
        gap: 6,
        alignItems: 'center',
        marginBottom: 8,
      },
      logLine: {
        fontFamily: 'ui-monospace, Consolas, monospace',
        fontSize: 11.5,
        whiteSpace: 'pre-wrap',
        padding: '2px 0',
        borderBottom: '1px dashed var(--dsw-alias-border-l1, rgba(0,0,0,.06))',
      },
    };

    function Section() {
      const [state, setState] = React.useState(null);
      const [draft, setDraft] = React.useState(null);
      const [emojiJson, setEmojiJson] = React.useState('{}');
      const [tab, setTab] = React.useState('总览');
      const [dirty, setDirty] = React.useState(false);
      const [busy, setBusy] = React.useState(false);
      const [notice, setNotice] = React.useState('');
      const [testRoom, setTestRoom] = React.useState('');

      const load = React.useCallback(async () => {
        const res = await get('/state');
        if (res && res.ok) {
          setState(res);
          setDraft(res.config);
          setEmojiJson(JSON.stringify(res.config.emojiMap || {}, null, 2));
          setDirty(false);
        }
      }, []);

      React.useEffect(() => {
        load();
      }, [load]);

      const patch = (key, value) => {
        setDraft((prev) => ({ ...(prev || {}), [key]: value }));
        setDirty(true);
      };

      const save = async () => {
        if (!draft) return;
        let parsedEmoji = draft.emojiMap || {};
        try {
          parsedEmoji = JSON.parse(emojiJson || '{}');
        } catch {
          setNotice('⚠ 表情映射 JSON 格式不正确，请检查后再保存');
          return;
        }
        setBusy(true);
        setNotice('正在保存…');
        const res = await post('/save', { ...draft, emojiMap: parsedEmoji });
        setBusy(false);
        if (res && res.ok) {
          if (res.state) setState(res.state);
          if (res.config) setDraft(res.config);
          setDirty(false);
          setNotice('已保存并热生效 ✓');
        } else {
          setNotice('保存失败：' + ((res && res.error) || '网络异常'));
        }
      };

      const sendTest = async () => {
        setBusy(true);
        setNotice('正在发送测试消息…');
        const res = await post('/test-send', { roomId: testRoom });
        setBusy(false);
        if (res && res.ok) {
          setNotice('✓ 测试消息已发送到青屿');
          await load();
        } else {
          setNotice('测试发送失败：' + ((res && res.error) || '未知错误'));
        }
      };

      if (!state || !draft) {
        return h('div', { style: S.wrap }, h('div', { style: S.dim }, '正在加载青屿 IM 插件状态…'));
      }

      const st = state.status || {};
      const rooms = Array.isArray(state.rooms) ? state.rooms : [];
      const sessions = Array.isArray(state.liveSessions) ? state.liveSessions : [];
      const logs = Array.isArray(state.logs) ? state.logs : [];
      const bindings = Array.isArray(draft.bindings) ? draft.bindings : [];

      const btn = (label, onClick, primary, disabled) =>
        h(
          'button',
          {
            type: 'button',
            style: primary ? S.btnOn : S.btn,
            disabled: Boolean(disabled),
            onClick,
          },
          label,
        );

      const fieldRow = (label, control, hint) =>
        h(
          'div',
          { style: S.row },
          h('div', { style: S.lab }, label),
          h('div', { style: S.ctl }, control, hint ? h('div', { style: S.hint }, hint) : null),
        );

      const checkbox = (checked, text, onChange) =>
        h(
          'label',
          { style: { display: 'inline-flex', alignItems: 'center', gap: 6, cursor: 'pointer' } },
          h('input', {
            type: 'checkbox',
            checked: Boolean(checked),
            onChange: (e) => onChange(e.target.checked),
          }),
          h('span', null, text),
        );

      // ─── 页签 1：总览 ───
      const overviewTab = h(
        'div',
        null,
        h(
          'div',
          { style: S.card },
          h('div', { style: S.h }, '连接与开关'),
          fieldRow(
            '总开关',
            checkbox(draft.enabled, '启用青屿 IM 双向互通', (v) => patch('enabled', v)),
            '关闭后断开 WebSocket 且不会收发任何消息。',
          ),
          fieldRow(
            '试运行（安全模式）',
            checkbox(draft.dryRun, '只记账不真发', (v) => patch('dryRun', v)),
            '开启后仅记录日志，不向青屿真实发消息（手动测试按钮除外）。',
          ),
          fieldRow(
            '青屿服务器地址',
            h('input', {
              style: S.input,
              placeholder: 'https://qy.example.com',
              value: draft.serverUrl || '',
              onChange: (e) => patch('serverUrl', e.target.value),
            }),
            '填你的青屿 v2.3 域名，支持自动推导 wss:///ws。',
          ),
          fieldRow(
            'Bot 接入 Token',
            h('input', {
              style: S.input,
              type: 'password',
              placeholder: 'qy_...',
              value: draft.botToken || '',
              onChange: (e) => patch('botToken', e.target.value),
            }),
            '在青屿客户端「设置 → Bot 账号管理」中签发并复制。',
          ),
          fieldRow(
            '白名单 UID',
            h('input', {
              style: S.input,
              placeholder: '10001',
              value: draft.whitelist || '',
              onChange: (e) => patch('whitelist', e.target.value),
            }),
            '逗号分隔；白名单用户可直连绑定会话并享有完整工具权限。',
          ),
          fieldRow(
            '非白名单只读工具白名单',
            h('input', {
              style: S.input,
              placeholder: 'web_search,web_fetch',
              value: draft.nonWhitelistTools ?? 'web_search,web_fetch',
              onChange: (e) => patch('nonWhitelistTools', e.target.value),
            }),
            '非白名单好友（如 10003）绝不进入主人的全权限绑定会话，且工具被严格限制在此列表内（留空 = 禁用全部工具）。',
          ),
        ),
        h(
          'div',
          { style: S.card },
          h('div', { style: S.h }, '一键测试连通性'),
          h(
            'div',
            { style: { display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' } },
            h(
              'select',
              {
                style: { ...S.input, width: 260 },
                value: testRoom,
                onChange: (e) => setTestRoom(e.target.value),
              },
              h('option', { value: '' }, '自动选第一条绑定房间'),
              ...rooms.map((r) =>
                h('option', { key: r.id, value: r.id }, `${r.title || r.id} (${r.id})`),
              ),
            ),
            btn('发送测试消息', sendTest, true, busy),
            btn('刷新状态', load, false, busy),
          ),
        ),
      );

      // ─── 页签 2：绑定 ───
      const updateBinding = (idx, key, val) => {
        const next = bindings.map((b, i) => {
          if (i !== idx) return b;
          const updated = { ...b, [key]: val };
          if (key === 'roomId') {
            updated.type = String(val || '').startsWith('group:') ? 'group' : 'dm';
            if (updated.type !== 'group') updated.gate = false;
          }
          return updated;
        });
        patch('bindings', next);
      };
      const addBinding = () => {
        const firstRoom = rooms[0] ? rooms[0].id : 'dm:10001_90001';
        const firstSession = sessions[0] ? sessions[0].id : '';
        patch('bindings', [
          ...bindings,
          {
            roomId: firstRoom,
            type: firstRoom.startsWith('group:') ? 'group' : 'dm',
            sessionId: firstSession,
            enabled: true,
            gate: firstRoom.startsWith('group:'),
            sendEnabled: true,
            receiveEnabled: true,
            note: '',
          },
        ]);
      };
      const removeBinding = (idx) => {
        patch(
          'bindings',
          bindings.filter((_, i) => i !== idx),
        );
      };

      const bindingsTab = h(
        'div',
        { style: S.card },
        h('div', { style: S.h }, '房间 ↔ DSH 会话绑定（私聊/群聊互不串话）'),
        h(
          'div',
          { style: { ...S.dim, marginBottom: 10 } },
          '一行 = 一个青屿房间绑定到一间活着的 DSH 会话。绑定的房间支持真正双向同步、多模态原图、群回复门槛与看门狗；未绑定的房间仍自动走白名单内置桥。',
        ),
        h(
          'div',
          { style: S.bindGrid },
          h('div', { style: S.dim }, '青屿房间 ID'),
          h('div', { style: S.dim }, '目标 DSH 会话 / agent-id'),
          h('div', { style: S.dim }, '收消息'),
          h('div', { style: S.dim }, '发消息'),
          h('div', { style: S.dim }, '群门槛'),
          h('div', { style: S.dim }, '操作'),
        ),
        bindings.length === 0
          ? h('div', { style: { ...S.dim, padding: '8px 0 12px' } }, '还没有绑定行，点下方「新增绑定」。')
          : bindings.map((b, idx) =>
              h(
                'div',
                { key: idx, style: S.bindGrid },
                h('input', {
                  style: S.input,
                  list: 'qy-rooms-datalist',
                  placeholder: 'dm:10001_90001',
                  value: b.roomId || '',
                  onChange: (e) => updateBinding(idx, 'roomId', e.target.value),
                }),
                h('input', {
                  style: S.input,
                  list: 'qy-sessions-datalist',
                  placeholder: '选择会话或直接填 sessionId / agent-id',
                  value: b.sessionId || '',
                  onChange: (e) => updateBinding(idx, 'sessionId', e.target.value),
                }),
                h('input', {
                  type: 'checkbox',
                  checked: Boolean(b.receiveEnabled),
                  onChange: (e) => updateBinding(idx, 'receiveEnabled', e.target.checked),
                }),
                h('input', {
                  type: 'checkbox',
                  checked: Boolean(b.sendEnabled),
                  onChange: (e) => updateBinding(idx, 'sendEnabled', e.target.checked),
                }),
                b.type === 'group'
                  ? h('input', {
                      type: 'checkbox',
                      checked: Boolean(b.gate),
                      onChange: (e) => updateBinding(idx, 'gate', e.target.checked),
                    })
                  : h('span', { style: S.dim }, '—'),
                btn('删', () => removeBinding(idx), false, false),
              ),
            ),
        h(
          'datalist',
          { id: 'qy-rooms-datalist' },
          ...rooms.map((r) =>
            h('option', { key: r.id, value: r.id }, r.title || r.id),
          ),
        ),
        h(
          'datalist',
          { id: 'qy-sessions-datalist' },
          ...sessions.flatMap((s) => [
            h('option', { key: s.id, value: s.id }, `${s.title} (session)`),
            ...(s.agentId
              ? [h('option', { key: 'ag_' + s.agentId, value: s.agentId }, `${s.title} (agent-id)`)]
              : []),
          ]),
        ),
        h('div', { style: { marginTop: 8 } }, btn('+ 新增绑定', addBinding, false, false)),
      );

      // ─── 页签 3：消息与媒体 ───
      const mediaTab = h(
        'div',
        null,
        h(
          'div',
          { style: S.card },
          h('div', { style: S.h }, '双向同步与节奏控制'),
          fieldRow(
            'DSH 主动说话同步到青屿',
            checkbox(draft.syncAllTurns, '全部完成轮次都同步发到绑定房间', (v) =>
              patch('syncAllTurns', v),
            ),
            '关闭时仅同步由青屿唤醒（及唤醒尾巴内）的轮次，避免你在 DSH 桌面自言自语刷屏手机。',
          ),
          fieldRow(
            '唤醒尾巴（秒）',
            h('input', {
              style: S.small,
              type: 'number',
              min: 0,
              max: 3600,
              value: draft.wakeTailSeconds ?? 180,
              onChange: (e) => patch('wakeTailSeconds', Number(e.target.value)),
            }),
            '青屿叫醒后的几分钟内，AI 后续补充的轮次也会同步回青屿（本地手打新消息立即清除尾巴）。',
          ),
          fieldRow(
            '连发攒批防抖（毫秒）',
            h('input', {
              style: S.small,
              type: 'number',
              min: 0,
              max: 10000,
              value: draft.batchWindowMs ?? 1500,
              onChange: (e) => patch('batchWindowMs', Number(e.target.value)),
            }),
            '短时间内连发多句自动合并为一条交给 DSH（填 0 关闭）。',
          ),
          fieldRow(
            '卡死看门狗（秒）',
            h('input', {
              style: S.small,
              type: 'number',
              min: 0,
              max: 1800,
              value: draft.watchdogSeconds ?? 180,
              onChange: (e) => patch('watchdogSeconds', Number(e.target.value)),
            }),
            '绑定会话超过该秒数无任何事件时自动释放占用并补投排队消息（填 0 关闭）。',
          ),
        ),
        h(
          'div',
          { style: S.card },
          h('div', { style: S.h }, '图文、贴纸与语音转写'),
          fieldRow(
            '收图（青屿 → DSH）',
            checkbox(draft.receiveImages, '下载原图落盘并交给多模态模型', (v) =>
              patch('receiveImages', v),
            ),
            '原图保存在 ~/.dsh/qingyu-bridge-inbox/，回发同一张图保留 GIF 动图。',
          ),
          fieldRow(
            '发图（DSH → 青屿）',
            checkbox(draft.sendImages, '自动上传回复中的图片与 ![alt](path) 贴纸', (v) =>
              patch('sendImages', v),
            ),
          ),
          fieldRow(
            '图片限额（张 / MB）',
            h(
              'div',
              { style: { display: 'flex', gap: 8, alignItems: 'center' } },
              h('input', {
                style: S.small,
                type: 'number',
                min: 1,
                max: 10,
                value: draft.maxImagesPerMsg ?? 4,
                onChange: (e) => patch('maxImagesPerMsg', Number(e.target.value)),
              }),
              h('span', { style: S.dim }, '张 / 单张最大'),
              h('input', {
                style: S.small,
                type: 'number',
                min: 1,
                max: 20,
                value: draft.maxImageMb ?? 10,
                onChange: (e) => patch('maxImageMb', Number(e.target.value)),
              }),
              h('span', { style: S.dim }, 'MB'),
            ),
          ),
          fieldRow(
            '贴纸相对路径根目录',
            h('input', {
              style: S.input,
              placeholder: '留空自动使用目标会话工作区目录',
              value: draft.imageRootDir || '',
              onChange: (e) => patch('imageRootDir', e.target.value),
            }),
          ),
          fieldRow(
            '表情占位符 [表情: 名称]',
            checkbox(draft.emojiPlaceholderEnabled, '启用自定义表情映射', (v) =>
              patch('emojiPlaceholderEnabled', v),
            ),
          ),
          fieldRow(
            '表情映射 JSON',
            h('textarea', {
              style: S.textarea,
              value: emojiJson,
              onChange: (e) => {
                setEmojiJson(e.target.value);
                setDirty(true);
              },
            }),
            '格式：{"猫": "D:\\\\stickers\\\\cat.gif"}，支持本地路径或 http(s) 直链。',
          ),
          fieldRow(
            '本机语音转写兜底命令',
            h('input', {
              style: S.input,
              placeholder: '例：python tools/asr_cli.py "{file}"',
              value: draft.voiceAsrCommand || '',
              onChange: (e) => patch('voiceAsrCommand', e.target.value),
            }),
            '优先使用青屿服务端 /api/transcribe；服务端未配 ASR 时自动降级跑此命令。',
          ),
        ),
      );

      // ─── 页签 4：群聊与门槛 ───
      const groupTab = h(
        'div',
        { style: S.card },
        h('div', { style: S.h }, '群聊触发与回复门槛'),
        fieldRow(
          '默认群聊触发策略',
          h(
            'select',
            {
              style: { ...S.input, width: 220 },
              value: draft.groupReplyMode || 'mention',
              onChange: (e) => patch('groupReplyMode', e.target.value),
            },
            h('option', { value: 'mention' }, 'mention（点名 / @ / 引用触发）'),
            h('option', { value: 'all' }, 'all（接收全部群消息）'),
          ),
          '若群绑定行勾选了「群门槛」，所有群消息都会转入并交由 AI 自主判断是否需要接话。',
        ),
        fieldRow(
          '被点名后接着听几条',
          h('input', {
            style: S.small,
            type: 'number',
            min: 0,
            max: 50,
            value: draft.followUpCount ?? 5,
            onChange: (e) => patch('followUpCount', Number(e.target.value)),
          }),
          '群里被 @ 或引用后，紧接着的普通消息也自动转入（0 = 关闭，按群独立计数）。',
        ),
        fieldRow(
          '接着听多少秒',
          h('input', {
            style: S.small,
            type: 'number',
            min: 0,
            max: 600,
            value: draft.followUpSeconds ?? 120,
            onChange: (e) => patch('followUpSeconds', Number(e.target.value)),
          }),
          '超时后自动退回「只听点名」。',
        ),
        fieldRow(
          '回复门槛真停轮',
          checkbox(draft.gateCancelTurn, 'AI 判定不回复时调用 agent.cancel 真停轮（省 Token）', (v) =>
            patch('gateCancelTurn', v),
          ),
          '在工具正常返回后的下一个 tick 停止本轮，不产生报错红字且避免模型继续白烧 Token。',
        ),
      );

      // ─── 页签 5：日志 ───
      const logsTab = h(
        'div',
        { style: S.card },
        h(
          'div',
          { style: { display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 } },
          h('div', { style: { ...S.h, margin: 0 } }, `运行日志（最近 ${logs.length} 条）`),
          btn('刷新日志', load, false, busy),
        ),
        logs.length === 0
          ? h('div', { style: S.dim }, '暂无日志')
          : h(
              'div',
              { style: { maxHeight: 360, overflowY: 'auto' } },
              ...[...logs].reverse().map((l, idx) =>
                h('div', { key: idx, style: S.logLine }, `[${l.time}] ${l.text}`),
              ),
            ),
      );

      const tabs = ['总览', '绑定', '消息与媒体', '群聊与门槛', '日志'];

      return h(
        'div',
        { style: S.wrap },
        h('div', { style: S.title }, '青屿 IM · DSH 双向互通'),
        h(
          'div',
          { style: S.dim },
          `v${state.version || '0.5.0'} ｜ 配置文件：${state.configFile || ''}`,
        ),
        st.connected
          ? h(
              'div',
              { style: { ...S.ok, marginTop: 6 } },
              `✓ 已连接青屿：${st.botNickname || 'DSH'}（UID ${st.botUid || '?'}）｜ ${st.wsUrl}`,
            )
          : h(
              'div',
              { style: { ...S.warn, marginTop: 6 } },
              `⚠ 未连接青屿${st.lastError ? '：' + st.lastError : '（请在总览页配置地址、Token 并开启总开关）'}`,
            ),
        h(
          'div',
          { style: S.tabBar },
          ...tabs.map((name) =>
            btn(name, () => setTab(name), tab === name, false),
          ),
        ),
        notice ? h('div', { style: { ...S.ok, marginBottom: 8 } }, notice) : null,
        tab === '总览' ? overviewTab : null,
        tab === '绑定' ? bindingsTab : null,
        tab === '消息与媒体' ? mediaTab : null,
        tab === '群聊与门槛' ? groupTab : null,
        tab === '日志' ? logsTab : null,
        dirty
          ? h(
              'div',
              { style: S.stickyBar },
              h('span', { style: S.warn }, '⚠ 有改动还没保存'),
              h('span', { style: S.dim }, '保存后自动热生效，配置保存在 ~/.dsh/ 不随插件重装丢失'),
              btn(busy ? '保存中…' : '保存设置', save, true, busy),
            )
          : null,
      );
    }

    function apply(ctx) {
      const slots = ctx.get('slots');
      if (slots === undefined) return;
      slots.inject('settings.section', () =>
        slots.register(
          {
            name: 'settings.section',
            id: 'qingyu-bridge',
            order: 55,
            label: () => '青屿 IM',
          },
          Section,
        ),
      );
    }

    exports.apply = apply;
    exports.inject = inject;
    return module.exports;
  },
});
