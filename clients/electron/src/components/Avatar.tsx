import React, { useEffect, useState } from 'react';

interface AvatarProps {
  name: string;
  src?: string;
  size?: number;
}

export const Avatar: React.FC<AvatarProps> = ({ name, src, size = 38 }) => {
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    setFailed(false);
  }, [src]);
  const letter = (name || '青').trim().slice(0, 1).toUpperCase();

  return (
    <div
      className="avatar"
      style={{
        width: size,
        height: size,
        fontSize: Math.max(12, Math.round(size * 0.42)),
      }}
    >
      {src && !failed ? (
        <img src={src} alt={name} onError={() => setFailed(true)} />
      ) : (
        <span>{letter}</span>
      )}
    </div>
  );
};
