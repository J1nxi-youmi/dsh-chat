import React, { useMemo, useRef, useState } from 'react';
import { Plus, Trash2, X } from 'lucide-react';
import type { QingyuApiClient } from '../services/api';
import type { CustomStickerItem } from '../types';

const COMMON_EMOJIS = [
  '😀', '😁', '😂', '🤣', '😊', '😍', '🥰', '😘',
  '😎', '🤔', '😅', '😭', '😤', '😡', '🥳', '🤩',
  '👍', '👎', '👏', '🙏', '🤝', '💪', '🎉', '🔥',
  '❤️', '🧡', '💚', '💙', '✨', '🌟', '🌙', '☕',
  '🍵', '🐱', '🐶', '🦊', '🐼', '🌸', '🍀', '📌',
];

interface StickerPanelProps {
  api: QingyuApiClient;
  stickers: CustomStickerItem[];
  onPickEmoji: (emoji: string) => void;
  onSendSticker: (sticker: CustomStickerItem) => void;
  onAddSticker: (file: File, label: string) => Promise<void>;
  onDeleteSticker: (id: string) => void;
  onClose: () => void;
}

export const StickerPanel: React.FC<StickerPanelProps> = ({
  api,
  stickers,
  onPickEmoji,
  onSendSticker,
  onAddSticker,
  onDeleteSticker,
  onClose,
}) => {
  const [tab, setTab] = useState<'emoji' | 'custom'>('emoji');
  const [search, setSearch] = useState('');
  const [uploading, setUploading] = useState(false);
  const inputRef = useRef<HTMLInputElement>(null);

  const filteredStickers = useMemo(() => {
    const q = search.trim().toLowerCase();
    const sorted = [...stickers].sort(
      (a, b) => (b.lastUsedAt || b.createdAt) - (a.lastUsedAt || a.createdAt),
    );
    if (!q) return sorted;
    return sorted.filter(
      (s) =>
        s.name.toLowerCase().includes(q) ||
        s.tags.some((t) => t.toLowerCase().includes(q)),
    );
  }, [stickers, search]);

  const handleFileSelected = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    setUploading(true);
    try {
      const baseName = file.name.replace(/\.[^.]+$/, '') || '自定义表情';
      await onAddSticker(file, baseName);
      setTab('custom');
    } finally {
      setUploading(false);
    }
  };

  return (
    <div className="sticker-popover" onClick={(e) => e.stopPropagation()}>
      <div className="sticker-header">
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 6 }}>
          <div className="tab-row" style={{ marginBottom: 0, flex: 1 }}>
            <button
              type="button"
              className={`tab-btn ${tab === 'emoji' ? 'active' : ''}`}
              style={{ height: 28, fontSize: 12 }}
              onClick={() => setTab('emoji')}
            >
              常用 Emoji
            </button>
            <button
              type="button"
              className={`tab-btn ${tab === 'custom' ? 'active' : ''}`}
              style={{ height: 28, fontSize: 12 }}
              onClick={() => setTab('custom')}
            >
              我的表情 ({stickers.length})
            </button>
          </div>
          <button type="button" className="icon-btn" style={{ width: 28, height: 28 }} onClick={onClose}>
            <X size={15} />
          </button>
        </div>

        {tab === 'custom' && (
          <div style={{ display: 'flex', gap: 6 }}>
            <input
              className="input"
              style={{ height: 30, fontSize: 12 }}
              placeholder="搜索表情名称或标签..."
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <input
              ref={inputRef}
              type="file"
              accept="image/png,image/jpeg,image/webp"
              style={{ display: 'none' }}
              onChange={(e) => void handleFileSelected(e)}
            />
            <button
              type="button"
              className="btn-secondary"
              style={{ height: 30, padding: '0 10px', fontSize: 12, flexShrink: 0 }}
              disabled={uploading}
              onClick={() => inputRef.current?.click()}
            >
              <Plus size={13} />
              <span>{uploading ? '上传中' : '添加'}</span>
            </button>
          </div>
        )}
      </div>

      {tab === 'emoji' ? (
        <div className="emoji-grid">
          {COMMON_EMOJIS.map((emoji) => (
            <button
              key={emoji}
              type="button"
              className="emoji-btn"
              onClick={() => onPickEmoji(emoji)}
            >
              {emoji}
            </button>
          ))}
        </div>
      ) : filteredStickers.length === 0 ? (
        <div className="field-hint" style={{ padding: 24, textAlign: 'center' }}>
          {stickers.length === 0 ? '还没有自定义表情，点右上角「+ 添加」上传图片吧。' : '没有匹配的表情'}
        </div>
      ) : (
        <div className="sticker-grid">
          {filteredStickers.map((item) => (
            <div
              key={item.id}
              className="sticker-tile"
              title={`${item.name}（点击直接发送）`}
              onClick={() => onSendSticker(item)}
              style={{ cursor: 'pointer' }}
            >
              <img src={api.resolveMediaUrl(item.mediaId)} alt={item.name} />
              <button
                type="button"
                className="sticker-del-btn"
                title="删除该表情"
                onClick={(e) => {
                  e.stopPropagation();
                  onDeleteSticker(item.id);
                }}
              >
                <Trash2 size={11} />
              </button>
            </div>
          ))}
        </div>
      )}
    </div>
  );
};
