import { concat, encodeAbiParameters, keccak256, type Hex } from "viem";

/** Merkle tree with sorted pairs. A node without a sibling moves up a level as it is. */
export class MerkleTree {
  private readonly levels: Hex[][];

  constructor(leaves: readonly Hex[]) {
    if (leaves.length === 0) throw new Error("merkle tree needs at least one leaf");
    this.levels = [[...leaves]];
    let level = this.levels[0]!;
    while (level.length > 1) {
      const next: Hex[] = [];
      for (let i = 0; i < level.length; i += 2) {
        const right = level[i + 1];
        next.push(right === undefined ? level[i]! : hashPair(level[i]!, right));
      }
      this.levels.push(next);
      level = next;
    }
  }

  get root(): Hex {
    return this.levels[this.levels.length - 1]![0]!;
  }

  proof(index: number): Hex[] {
    if (index < 0 || index >= this.levels[0]!.length) throw new Error(`no leaf at index ${index}`);
    const path: Hex[] = [];
    for (const level of this.levels.slice(0, -1)) {
      const sibling = level[index ^ 1];
      if (sibling !== undefined) path.push(sibling);
      index >>= 1;
    }
    return path;
  }
}

function hashPair(a: Hex, b: Hex): Hex {
  return keccak256(BigInt(a) < BigInt(b) ? concat([a, b]) : concat([b, a]));
}

/** The set of token ids a criteria bid accepts. */
export class TokenSet {
  readonly ids: readonly bigint[];
  private readonly tree: MerkleTree;

  constructor(ids: Iterable<bigint>) {
    this.ids = [...new Set(ids)].sort((a, b) => (a < b ? -1 : 1));
    this.tree = new MerkleTree(
      this.ids.map((id) => keccak256(encodeAbiParameters([{ type: "uint256" }], [id]))),
    );
  }

  /** Goes into `order.identifier`. */
  get identifier(): bigint {
    return BigInt(this.tree.root);
  }

  proof(id: bigint): Hex[] {
    const index = this.ids.indexOf(id);
    if (index === -1) throw new Error(`token ${id} is not in the set`);
    return this.tree.proof(index);
  }
}
