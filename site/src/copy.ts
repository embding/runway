/** Adds a Copy button beside every command. */
export function copyButtons(): void {
  for (const item of document.querySelectorAll<HTMLElement>('.commands li')) {
    const code = item.querySelector('code');
    const title = item.querySelector('h3')?.textContent ?? 'commands';
    if (!code || !navigator.clipboard) continue;

    const button = document.createElement('button');
    button.type = 'button';
    button.className = 'copy';
    button.textContent = 'Copy';
    button.setAttribute('aria-label', `Copy: ${title}`);

    let reset = 0;
    const say = (text: string): void => {
      button.textContent = text;
      button.setAttribute('aria-label', `${text}: ${title}`);
      clearTimeout(reset);
      reset = window.setTimeout(() => {
        button.textContent = 'Copy';
        button.setAttribute('aria-label', `Copy: ${title}`);
      }, 1800);
    };
    button.addEventListener('click', () => {
      navigator.clipboard.writeText(code.textContent ?? '').then(
        () => say('Copied'),
        () => say('Couldn’t copy'),
      );
    });
    item.append(button);
  }
}
