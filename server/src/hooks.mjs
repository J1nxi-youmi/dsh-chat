/**
 * 预留给后续 DSH Bot / 外部插件接入的消息收发钩子注册表。
 *
 * 插件示例：
 * hooks.register({
 *   name: 'dsh-bot',
 *   async onMessage(ctx) {
 *     if (ctx.message.content === '/ping') {
 *       await ctx.reply('pong', { senderUid: '90001' });
 *     }
 *   },
 * });
 */
export class PluginHookRegistry {
  #hooks = [];

  register(hook) {
    if (!hook || typeof hook.name !== 'string' || !hook.name.trim()) {
      throw new Error('hook.name 不能为空');
    }
    this.#hooks.push(hook);
    return () => {
      const idx = this.#hooks.indexOf(hook);
      if (idx >= 0) this.#hooks.splice(idx, 1);
    };
  }

  async emitMessage(ctx) {
    for (const hook of this.#hooks) {
      if (typeof hook.onMessage !== 'function') continue;
      try {
        await hook.onMessage(ctx);
      } catch (err) {
        console.error(`[hook:${hook.name}] onMessage 执行异常:`, err);
      }
    }
  }

  async emitRecall(ctx) {
    for (const hook of this.#hooks) {
      if (typeof hook.onRecall !== 'function') continue;
      try {
        await hook.onRecall(ctx);
      } catch (err) {
        console.error(`[hook:${hook.name}] onRecall 执行异常:`, err);
      }
    }
  }
}
