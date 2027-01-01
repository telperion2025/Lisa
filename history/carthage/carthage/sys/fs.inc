{ fs.inc - the Carthage file system's layout on disk, shared by the
  kernel (ffs.pas), the host's root disk builder (carthage/tools/
  mkroot.pas) and fsck.

  A Berkeley fast file system, cut down: 1024-byte blocks with no
  fragments and no rotational layout, but the FFS shape: a superblock,
  then cylinder groups that each keep their own header (free block and
  inode bitmaps), inode table and data blocks, so a file's inode and its
  blocks are allocated near each other. Inodes are 4.4BSD's 128-byte
  dinode (12 direct blocks, then single, double and triple indirect);
  directories are 4.4BSD's (d_ino, d_reclen, d_type, d_namlen, name) in
  512-byte chunks. All numbers are big-endian, as the 68000 keeps them.

  On the disk (512-byte sectors), from the disk label in the boot block:
  sector 0 the boot block, then the kernel, then the file system, then
  the swap area.

  Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE). }

const
  FS_MAGIC = $011954;       { 4.4BSD's FS_MAGIC }
  CG_MAGIC = $090255;
  BSIZE = 1024;
  BSHIFT = 10;
  SECPERBLK = 2;
  NINDIR = 256;
  NDADDR = 12;
  NIADDR = 3;
  DIRBLKSIZ = 512;
  ROOTINO = 2;
  MAXNAMLEN = 255;
  INOSZ = 128;
  INOPB = 8;
  SBLOCK = 1;               { the superblock's block }
  CGOFFSET = 2;             { the first cylinder group's block }
  MAXBPG = 2048;            { blocks a cylinder group can map }
  MAXIPG = 512;             { inodes a cylinder group can have }
  LABEL_MAGIC = $43525447;  { 'CRTG' }
  LABEL_OFFSET = $1E0;      { in the boot block's data }

type
  { the disk label, the boot block's last 32 bytes }
  TDiskLabel = packed record
    dl_magic: LongInt;
    dl_kstart, dl_kblocks, dl_kaddr: LongInt;
    dl_fsstart, dl_fssize: LongInt;     { sectors }
    dl_swstart, dl_swsize: LongInt;     { sectors }
  end;

  TSuper = packed record
    fs_magic: LongInt;
    fs_bsize: LongInt;
    fs_size: LongInt;       { blocks in the file system }
    fs_ncg: LongInt;
    fs_bpg: LongInt;        { blocks per cylinder group }
    fs_ipg: LongInt;        { inodes per cylinder group }
    fs_iblkno: LongInt;     { the inode table's block in a group }
    fs_dblkno: LongInt;     { the first data block in a group }
    fs_nbfree: LongInt;
    fs_nifree: LongInt;
    fs_ndir: LongInt;
    fs_clean: LongInt;      { 1 when unmounted cleanly }
    fs_time: LongInt;
    fs_fmod: LongInt;
    fs_spare: packed array[0..17] of LongInt;
  end;

  TCg = packed record
    cg_magic: LongInt;
    cg_cgx: LongInt;
    cg_ndblk: LongInt;      { blocks in this group }
    cg_nbfree: LongInt;
    cg_nifree: LongInt;
    cg_ndir: LongInt;
    cg_rotor: LongInt;      { where the last block was found }
    cg_irotor: LongInt;
    cg_iused: packed array[0..MAXIPG div 8 - 1] of Byte;   { 1 = in use }
    cg_free: packed array[0..MAXBPG div 8 - 1] of Byte;    { 1 = free }
  end;
  PCg = ^TCg;

  TDinode = packed record
    di_mode: Word;
    di_nlink: SmallInt;
    di_oldids: LongInt;
    di_sizehi: LongInt;
    di_size: LongInt;
    di_atime, di_atimensec: LongInt;
    di_mtime, di_mtimensec: LongInt;
    di_ctime, di_ctimensec: LongInt;
    di_db: packed array[0..NDADDR - 1] of LongInt;
    di_ib: packed array[0..NIADDR - 1] of LongInt;
    di_flags: LongWord;
    di_blocks: LongInt;     { sectors held }
    di_gen: LongInt;
    di_uid: LongWord;
    di_gid: LongWord;
    di_spare: packed array[0..1] of LongInt;
  end;
  PDinode = ^TDinode;

  TDirect = packed record
    d_ino: LongWord;
    d_reclen: Word;
    d_type: Byte;
    d_namlen: Byte;
    d_name: packed array[0..MAXNAMLEN] of Char;
  end;
  PDirect = ^TDirect;

{ a directory entry with an n-character name takes 8 + n + 1 bytes,
  rounded up to 4: (12 + n) and not 3 }
