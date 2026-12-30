// A place whose words change keeps the room of its longest ones, so nothing on the page moves (`.kx-words` in build.mjs).
export const longest = (words) => words.reduce((a, b) => (b.length > a.length ? b : a));
