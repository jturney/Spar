/**
 * Getting a Mermaid diagram's markup past a content security policy that has no inline styles.
 *
 * Mermaid 13 draws its theme in `style=""` attributes (the whole theme sits on the root `svg`, and
 * its labels carry more) and in a `<style>` element. A page whose policy is `style-src 'self'`
 * refuses both, and the diagram comes out as black boxes. Setting a style through the CSSOM is
 * allowed, so the markup is cleaned of its `style` attributes before it is parsed, which is when
 * a browser would check them, and their declarations are set through the CSSOM afterwards.
 */

/** A character that can't be in a name, so it ends one: whitespace, `=`, `/` and `>`. */
function endsName(character: string): boolean {
  return character === "=" || character === "/" || character === ">" || /\s/.test(character);
}

/**
 * Renames every attribute called `style` in XML markup to `name`, and changes nothing else.
 *
 * The markup is read the way an XML parser reads it, one tag at a time, so the word `style` in
 * text, in a comment, in a CDATA section or inside another attribute's value (`title="a style=b"`)
 * is left alone; so is an attribute that only ends in it (`data-style`) or has a prefix
 * (`xlink:style`), which is another attribute. It throws a `SyntaxError` on markup it can't read,
 * which an XML parser would refuse too.
 *
 * @param markup The XML of the diagram, as Mermaid wrote it.
 * @param name The attribute name to put in place of `style`. It must be one the markup can't
 *   have (the caller makes it unguessable), or the page could not tell which attributes moved.
 */
export function renameStyleAttributes(markup: string, name: string): string {
  let result = "";
  let copied = 0;
  let index = 0;
  const fail = (what: string): never => {
    throw new SyntaxError(`${what} at ${index} in the diagram's markup`);
  };
  const skipTo = (end: string): void => {
    const found = markup.indexOf(end, index);
    if (found < 0) {
      fail(`no ${JSON.stringify(end)} to end the construct that starts`);
    }
    index = found + end.length;
  };
  const skipSpace = (): void => {
    while (index < markup.length && /\s/.test(markup.charAt(index))) {
      index++;
    }
  };
  while (index < markup.length) {
    const open = markup.indexOf("<", index);
    if (open < 0) {
      break;
    }
    index = open;
    if (markup.startsWith("<!--", index)) {
      skipTo("-->");
    } else if (markup.startsWith("<![CDATA[", index)) {
      skipTo("]]>");
    } else if (markup.startsWith("<?", index)) {
      skipTo("?>");
    } else if (markup.startsWith("<!", index)) {
      skipTo(">");
    } else if (markup.startsWith("</", index)) {
      skipTo(">");
    } else {
      // A start tag: its name, then attributes until `>` or `/>`.
      index++;
      while (index < markup.length && !endsName(markup.charAt(index))) {
        index++;
      }
      for (;;) {
        skipSpace();
        const character = markup.charAt(index);
        if (character === ">") {
          index++;
          break;
        }
        if (character === "/") {
          index++;
          continue;
        }
        if (index >= markup.length) {
          fail("a tag that never ends");
        }
        const start = index;
        while (index < markup.length && !endsName(markup.charAt(index))) {
          index++;
        }
        if (index === start) {
          fail("an attribute with no name");
        }
        const attribute = markup.slice(start, index);
        skipSpace();
        if (markup.charAt(index) !== "=") {
          // Not XML (a bare attribute), but the same walk applies: there is no value to skip.
          if (attribute === "style") {
            result += markup.slice(copied, start) + name;
            copied = start + attribute.length;
          }
          continue;
        }
        index++;
        skipSpace();
        const quote = markup.charAt(index);
        if (quote !== '"' && quote !== "'") {
          fail("an attribute value that isn't quoted");
        }
        const close = markup.indexOf(quote, index + 1);
        if (close < 0) {
          fail("an attribute value that never ends");
        }
        index = close + 1;
        if (attribute === "style") {
          result += markup.slice(copied, start) + name;
          copied = start + attribute.length;
        }
      }
    }
  }
  return result + markup.slice(copied);
}

/** A name for the renamed attribute that the diagram's own markup can't contain: random, so no author can guess it. */
export function movedStyleName(random: (bytes: Uint32Array<ArrayBuffer>) => Uint32Array<ArrayBuffer> = (bytes) => crypto.getRandomValues(bytes)): string {
  return `data-spar-style-${[...random(new Uint32Array(2))].map((word) => word.toString(36)).join("")}`;
}
