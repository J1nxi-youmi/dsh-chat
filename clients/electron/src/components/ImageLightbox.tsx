import React, { useEffect, useState } from 'react';
import { Download, RotateCcw, X, ZoomIn, ZoomOut } from 'lucide-react';

interface ImageLightboxProps {
  src: string;
  filename?: string;
  onClose: () => void;
  onNotify: (text: string) => void;
}

export const ImageLightbox: React.FC<ImageLightboxProps> = ({
  src,
  filename,
  onClose,
  onNotify,
}) => {
  const [scale, setScale] = useState(1);

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [onClose]);

  const handleSaveAs = async () => {
    if (window.qingyuAPI) {
      const res = await window.qingyuAPI.saveMediaAs({
        url: src,
        filename: filename || 'qingyu-image.png',
      });
      if (res.ok) {
        onNotify('图片已保存');
      } else if (!res.canceled && res.error) {
        onNotify(res.error);
      }
      return;
    }
    const a = document.createElement('a');
    a.href = src;
    a.download = filename || 'qingyu-image.png';
    a.click();
  };

  return (
    <div
      className="lightbox-backdrop"
      onClick={onClose}
      onWheel={(e) => {
        e.preventDefault();
        setScale((prev) => {
          const next = e.deltaY < 0 ? prev + 0.15 : prev - 0.15;
          return Math.min(3, Math.max(0.4, Number(next.toFixed(2))));
        });
      }}
    >
      <img
        src={src}
        alt={filename || '预览图片'}
        className="lightbox-img"
        style={{
          transform: scale === 1 ? undefined : `scale(${scale})`,
          transition: 'transform 0.1s ease',
        }}
        onClick={(e) => e.stopPropagation()}
      />

      <div className="lightbox-toolbar" onClick={(e) => e.stopPropagation()}>
        <button
          type="button"
          className="lightbox-btn"
          title="缩小"
          onClick={() => setScale((s) => Math.max(0.4, Number((s - 0.2).toFixed(2))))}
        >
          <ZoomOut size={16} />
        </button>
        <button
          type="button"
          className="lightbox-btn"
          title="1:1 复位"
          onClick={() => setScale(1)}
        >
          <RotateCcw size={15} />
          <span>{Math.round(scale * 100)}%</span>
        </button>
        <button
          type="button"
          className="lightbox-btn"
          title="放大"
          onClick={() => setScale((s) => Math.min(3, Number((s + 0.2).toFixed(2))))}
        >
          <ZoomIn size={16} />
        </button>
        <button type="button" className="lightbox-btn" onClick={() => void handleSaveAs()}>
          <Download size={15} />
          <span>另存为</span>
        </button>
        <button type="button" className="lightbox-btn" title="关闭 (ESC)" onClick={onClose}>
          <X size={16} />
        </button>
      </div>
    </div>
  );
};
