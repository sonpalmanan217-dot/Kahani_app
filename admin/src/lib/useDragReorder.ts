import { useState, type DragEvent } from 'react';
import { moveItem } from './reorder';

/** Minimal HTML5 drag-and-drop row reordering for tables. */
export function useDragReorder<T>(items: T[], onReorder: (next: T[]) => void) {
  const [from, setFrom] = useState<number | null>(null);
  const [over, setOver] = useState<number | null>(null);
  const rowProps = (i: number) => ({
    draggable: true,
    onDragStart: (e: DragEvent) => {
      setFrom(i);
      e.dataTransfer.effectAllowed = 'move';
      e.dataTransfer.setData('text/plain', String(i));
    },
    onDragOver: (e: DragEvent) => {
      e.preventDefault();
      if (over !== i) setOver(i);
    },
    onDragEnd: () => {
      setFrom(null);
      setOver(null);
    },
    onDrop: (e: DragEvent) => {
      e.preventDefault();
      if (from !== null && from !== i) onReorder(moveItem(items, from, i));
      setFrom(null);
      setOver(null);
    },
    className: from === i ? 'dragging' : over === i && from !== null ? 'drop-target' : '',
  });
  return { rowProps, move: (a: number, b: number) => onReorder(moveItem(items, a, b)) };
}
