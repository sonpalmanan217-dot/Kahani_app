import { describe, expect, it } from 'vitest';
import { withContentEvents } from '../api';

class Fake {
  n = 0;
  async saveEpisode() {
    this.n++;
    return this.n;
  }
  async listEpisodes() {
    return [this.n];
  }
  async deleteShort() {
    throw new Error('nope');
  }
}

describe('content writes trigger the catalog auto-publish', () => {
  it('fires after successful writes only, keeps `this` and return values', async () => {
    const ev = new EventTarget();
    let fired = 0;
    ev.addEventListener('changed', () => fired++);
    const api = withContentEvents(new Fake(), ev);
    expect(await api.saveEpisode()).toBe(1);
    expect(fired).toBe(1);
    expect(await api.listEpisodes()).toEqual([1]);
    expect(fired).toBe(1);
    await expect(api.deleteShort()).rejects.toThrow('nope');
    expect(fired).toBe(1);
  });
});
