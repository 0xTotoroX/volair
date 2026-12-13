import type { Entry, catalog } from "./catalog";
export interface AtlasView {
  refresh(): void;
  overview(): void;
  prepare(): void;
  replay(): void;
  destroy(): void;
}
export function mountMap(
  root: HTMLElement,
  host: {
    data(): ReturnType<typeof catalog>;
    motion(): boolean;
    graph(): Promise<void>;
    open(entry: Entry, newTab: boolean): void;
    swap(from: string, to: string): Promise<void>;
  },
): AtlasView;
