use crate::SortedSlabIndices;
use serde::{Serialize, Serializer, ser::SerializeMap};
use std::sync::OnceLock;

type Entry = (Box<str>, SortedSlabIndices);
const BLOCK: usize = 256;

// One bit per hashed byte pair. Collisions and stale bits left by removals
// only cost an extra check by the original matcher. No bitmap is persisted.
#[derive(Default)]
struct Pairs([u64; 32]);

impl Pairs {
    fn bit(pair: &[u8]) -> usize {
        let a = usize::from(pair[0].to_ascii_lowercase());
        let b = usize::from(pair[1].to_ascii_lowercase());
        (a * 67 + b) & 2047
    }

    fn add(&mut self, name: &str) {
        for pair in name.as_bytes().windows(2) {
            let bit = Self::bit(pair);
            self.0[bit / 64] |= 1 << (bit % 64);
        }
    }
}

pub(crate) struct Block {
    pub(crate) entries: Vec<Entry>,
    pairs: OnceLock<Box<Pairs>>,
}

impl Block {
    fn new(entries: Vec<Entry>) -> Self {
        Self {
            entries,
            pairs: OnceLock::new(),
        }
    }

    fn insert(&mut self, index: usize, entry: Entry) {
        if let Some(pairs) = self.pairs.get_mut() {
            pairs.add(&entry.0);
        }
        if self.entries.len() == self.entries.capacity() {
            self.entries.reserve_exact(16);
        }
        self.entries.insert(index, entry);
    }

    fn pairs(&self) -> &Pairs {
        self.pairs.get_or_init(|| {
            let mut pairs = Box::<Pairs>::default();
            for (name, _) in &self.entries {
                pairs.add(name);
            }
            pairs
        })
    }

    pub(crate) fn may_contain(&self, required: &[usize]) -> bool {
        if required.is_empty() {
            return true;
        }
        let pairs = self.pairs();
        required
            .iter()
            .all(|bit| pairs.0[bit / 64] & (1 << (bit % 64)) != 0)
    }

    pub(crate) fn required_pairs(text: &str, insensitive: bool) -> Vec<usize> {
        // Only use pairs with identical bytes after ASCII folding. Unicode
        // simple folding also matches K and S to the Kelvin sign and long s.
        let ascii_or_han = text
            .chars()
            .all(|c| c.is_ascii() || ('一'..='鿿').contains(&c));
        text.as_bytes()
            .windows(2)
            .filter(|pair| {
                !insensitive
                    || pair.iter().all(|b| {
                        (ascii_or_han || b.is_ascii())
                            && !matches!(b.to_ascii_lowercase(), b'k' | b's')
                    })
            })
            .take(8)
            .map(Pairs::bit)
            .collect()
    }
}

/// Sorted leaves shared by snapshot loading, parallel scans and live edits.
/// Moving an entry never moves the boxed text referenced by slab nodes.
#[derive(Default)]
pub(crate) struct NameMap {
    pub(crate) blocks: Vec<Block>,
    pub(crate) len: usize,
}

impl NameMap {
    pub(crate) fn iter(&self) -> impl Iterator<Item = &Entry> {
        self.blocks.iter().flat_map(|b| &b.entries)
    }

    pub(crate) fn last(&self) -> Option<&str> {
        Some(&self.blocks.last()?.entries.last()?.0)
    }

    /// The decoder validates order as it goes. Never allocate based on an
    /// untrusted map length or stage a second copy of the entire dictionary.
    pub(crate) fn push_sorted(&mut self, entry: Entry) {
        if self.blocks.last().is_none_or(|b| b.entries.len() == BLOCK) {
            self.blocks.push(Block::new(Vec::with_capacity(BLOCK)));
        }
        let block = self.blocks.last_mut().unwrap();
        block.insert(block.entries.len(), entry);
        self.len += 1;
    }

    fn block(&self, name: &str) -> usize {
        self.blocks
            .partition_point(|b| b.entries.last().unwrap().0.as_ref() < name)
    }

    fn position(&self, name: &str) -> Option<(usize, usize)> {
        let i = self.block(name);
        let j = self
            .blocks
            .get(i)?
            .entries
            .binary_search_by(|(key, _)| key.as_ref().cmp(name))
            .ok()?;
        Some((i, j))
    }

    pub(crate) fn get(&self, name: &str) -> Option<&SortedSlabIndices> {
        let (i, j) = self.position(name)?;
        Some(&self.blocks[i].entries[j].1)
    }

    pub(crate) fn entry_mut(&mut self, name: &str) -> Option<&mut Entry> {
        let (i, j) = self.position(name)?;
        Some(&mut self.blocks[i].entries[j])
    }

    pub(crate) fn from(&self, prefix: &str) -> impl Iterator<Item = &Entry> {
        let blocks = &self.blocks[self.block(prefix)..];
        let skip = blocks.first().map_or(0, |b| {
            b.entries
                .partition_point(|(name, _)| name.as_ref() < prefix)
        });
        let first = blocks.first().map_or(&[][..], |b| &b.entries[skip..]);
        first
            .iter()
            .chain(blocks.iter().skip(1).flat_map(|b| &b.entries))
    }

    pub(crate) fn dense_prefix(&self, prefix: &str) -> bool {
        let quarter = self.blocks.len().div_ceil(4);
        self.blocks
            .get(self.block(prefix) + quarter)
            .is_some_and(|b| b.entries[0].0.starts_with(prefix))
    }

    pub(crate) fn insert(&mut self, name: Box<str>, indices: SortedSlabIndices) {
        let i = self.block(&name);
        if i == self.blocks.len() {
            self.push_sorted((name, indices));
            return;
        }
        let block = &mut self.blocks[i];
        let j = block
            .entries
            .binary_search_by(|(key, _)| key.cmp(&name))
            .expect_err("duplicate name");
        if block.entries.len() == BLOCK {
            let mut right = Block::new(block.entries.split_off(BLOCK / 2));
            block.entries.shrink_to(BLOCK / 2 + 16);
            block.pairs.take();
            if j < BLOCK / 2 {
                block.insert(j, (name, indices));
            } else {
                right.insert(j - BLOCK / 2, (name, indices));
            }
            self.blocks.insert(i + 1, right);
        } else {
            block.insert(j, (name, indices));
        }
        self.len += 1;
    }

    pub(crate) fn remove_entry(&mut self, name: &str) -> Option<Entry> {
        let (i, j) = self.position(name)?;
        let entry = self.blocks[i].entries.remove(j);
        self.len -= 1;
        if self.blocks[i].entries.is_empty() {
            self.blocks.remove(i);
        } else if self.blocks[i].entries.len() < BLOCK / 4 && self.blocks.len() > 1 {
            let left = i.min(self.blocks.len() - 2);
            if self.blocks[left].entries.len() + self.blocks[left + 1].entries.len() <= BLOCK {
                let next = self.blocks.remove(left + 1);
                let block = &mut self.blocks[left];
                block.entries.reserve_exact(next.entries.len());
                block.entries.extend(next.entries);
                block.pairs.take();
            }
        }
        Some(entry)
    }
}

// Keep the exact map encoding of v7–v10, independent of block boundaries.
impl Serialize for NameMap {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let mut map = serializer.serialize_map(Some(self.len))?;
        for (name, indices) in self.iter() {
            map.serialize_entry(name, indices)?;
        }
        map.end()
    }
}

#[cfg(test)]
impl std::ops::Index<&str> for NameMap {
    type Output = SortedSlabIndices;
    fn index(&self, name: &str) -> &Self::Output {
        self.get(name).unwrap()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SlabIndex;
    use std::collections::BTreeMap;

    #[test]
    fn split_merge_and_snapshot_match_the_ordered_map() {
        let mut map = NameMap::default();
        let mut reference = BTreeMap::new();
        for round in 0..3 {
            for i in 0..4096 {
                let n = (i * 1543 + round) % 4096;
                let name = format!("年份-{n:04}");
                if map.get(&name).is_none() {
                    let posting = SortedSlabIndices::new(SlabIndex::new(n));
                    reference.insert(name.clone(), posting.clone());
                    map.insert(name.into_boxed_str(), posting);
                }
            }
            for i in 0..4096 {
                if (i + round) % 19 != 0 {
                    let name = format!("年份-{i:04}");
                    assert!(map.remove_entry(&name).is_some());
                    reference.remove(&name);
                }
            }
            assert_eq!(map.len, reference.len());
            assert_eq!(
                postcard::to_stdvec(&map).unwrap(),
                postcard::to_stdvec(&reference).unwrap()
            );
            for name in reference.keys() {
                assert_eq!(map.from(name).next().unwrap().0.as_ref(), name);
                assert!(
                    map.blocks[map.block(name)].may_contain(&Block::required_pairs(name, true))
                );
            }
        }
        for name in reference.keys() {
            assert!(map.remove_entry(name).is_some());
        }
        assert!(map.blocks.is_empty());
        assert!(map.from("").next().is_none());
    }
}
