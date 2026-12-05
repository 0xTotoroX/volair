export interface BookmarkBundle {
  lists: Array<{ title: string; items: Array<{ name: string; url: string }> }>;
}
