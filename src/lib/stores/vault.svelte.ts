import { api } from "../api/tauri";
import { sessionsStore } from "./sessions.svelte";
import type {
  Group,
  Host,
  HostInput,
  KnownHost,
  Snippet,
  SnippetInput,
  SshKey,
  SshKeyInput,
  VaultStatus,
} from "../types";

class VaultStore {
  status = $state<VaultStatus>({
    initialized: false,
    unlocked: false,
    uses_keyring: false,
    has_master_password: false,
  });
  loading = $state(true);
  groups = $state<Group[]>([]);
  hosts = $state<Host[]>([]);
  sshKeys = $state<SshKey[]>([]);
  knownHosts = $state<KnownHost[]>([]);
  snippets = $state<Snippet[]>([]);

  async refreshStatus() {
    this.loading = true;
    try {
      this.status = await api.vaultStatus();
      if (this.status.unlocked) {
        await this.loadAll();
      }
    } finally {
      this.loading = false;
    }
  }

  async initVault(masterPassword: string | null, useKeyring: boolean) {
    this.status = await api.vaultInit(masterPassword, useKeyring);
    if (this.status.unlocked) {
      await this.loadAll();
    }
  }

  async unlockVault(masterPassword: string, rememberInKeyring: boolean) {
    this.status = await api.vaultUnlock(masterPassword, rememberInKeyring);
    if (this.status.unlocked) {
      await this.loadAll();
    }
  }

  async unlockVaultFromKeyring() {
    this.status = await api.vaultUnlockKeyring();
    if (this.status.unlocked) {
      await this.loadAll();
    }
  }

  async lockVault() {
    await sessionsStore.closeAll();
    await api.vaultLock();
    this.status = await api.vaultStatus().catch(() => ({
      ...this.status,
      unlocked: false,
    }));
    this.groups = [];
    this.hosts = [];
    this.sshKeys = [];
    this.knownHosts = [];
    this.snippets = [];
  }

  async loadAll() {
    const [groups, hosts, keys, known, snippets] = await Promise.all([
      api.listGroups(),
      api.listHosts(),
      api.listSshKeys(),
      api.listKnownHosts(),
      api.listSnippets(),
    ]);
    this.groups = groups;
    this.hosts = hosts;
    this.sshKeys = keys;
    this.knownHosts = known;
    this.snippets = snippets;
  }

  async saveGroup(input: {
    id?: string | null;
    name: string;
    parent_id?: string | null;
    color: string;
  }) {
    const saved = await api.saveGroup(input);
    this.groups = await api.listGroups();
    return saved;
  }

  async deleteGroup(id: string) {
    await api.deleteGroup(id);
    this.groups = await api.listGroups();
    this.hosts = await api.listHosts();
  }

  async saveHost(input: HostInput) {
    const saved = await api.saveHost(input);
    this.hosts = await api.listHosts();
    return saved;
  }

  async duplicateHost(host: Host) {
    const baseLabel =
      host.label.replace(/\s+\(Copy(?:\s+\d+)?\)$/i, "").trim() || host.hostname;
    const existingLabels = new Set(
      this.hosts.map((h) => h.label.trim().toLowerCase()),
    );
    let nextLabel = `${baseLabel} (Copy)`;
    let counter = 2;
    while (existingLabels.has(nextLabel.toLowerCase())) {
      nextLabel = `${baseLabel} (Copy ${counter})`;
      counter += 1;
    }

    return await this.saveHost({
      id: null,
      group_id: host.group_id,
      label: nextLabel,
      hostname: host.hostname,
      port: host.port,
      username: host.username,
      auth_type: host.auth_type,
      password: null,
      key_id: host.auth_type === "key" ? host.key_id : null,
      tags: [...host.tags],
      color: host.color,
      keepalive_secs: host.keepalive_secs,
      startup_command: host.startup_command,
    });
  }

  async deleteHost(id: string) {
    await api.deleteHost(id);
    this.hosts = await api.listHosts();
  }

  async saveSshKey(input: SshKeyInput) {
    const saved = await api.saveSshKey(input);
    this.sshKeys = await api.listSshKeys();
    return saved;
  }

  async deleteSshKey(id: string) {
    await api.deleteSshKey(id);
    this.sshKeys = await api.listSshKeys();
    this.hosts = await api.listHosts();
  }

  async deleteKnownHost(hostnamePort: string, keyType?: string | null) {
    await api.deleteKnownHost(hostnamePort, keyType);
    this.knownHosts = await api.listKnownHosts();
  }

  async refreshKnownHosts() {
    this.knownHosts = await api.listKnownHosts();
  }

  async saveSnippet(input: SnippetInput) {
    const saved = await api.saveSnippet(input);
    this.snippets = await api.listSnippets();
    return saved;
  }

  async deleteSnippet(id: string) {
    await api.deleteSnippet(id);
    this.snippets = await api.listSnippets();
  }
}

export const vaultStore = new VaultStore();
