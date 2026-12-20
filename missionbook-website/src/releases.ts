export type ReleasePlatform = 'android' | 'windows'

export interface StableRelease {
  platform: ReleasePlatform
  arch: string
  version: string
  buildNumber: number
  downloadUrl: string
  sha256: string
}

const targets: Record<ReleasePlatform, string> = {
  android: 'arm64',
  windows: 'x64',
}

export async function fetchStableRelease(
  platform: ReleasePlatform,
  signal?: AbortSignal,
): Promise<StableRelease | null> {
  const arch = targets[platform]
  const query = new URLSearchParams({
    platform,
    arch,
    channel: 'stable',
    buildNumber: '1',
  })
  const response = await fetch(`/api/v1/releases/check?${query.toString()}`, {
    signal,
    headers: { Accept: 'application/json' },
  })
  if (!response.ok) throw new Error(`发布检查失败：${response.status}`)
  const payload: unknown = await response.json()
  return parseRelease(payload, platform, arch)
}

function parseRelease(payload: unknown, platform: ReleasePlatform, arch: string): StableRelease | null {
  if (!isRecord(payload)) throw new Error('发布检查返回格式无效')
  if (payload.release === null) return null
  const release = payload.release
  if (
    !isRecord(release) ||
    release.platform !== platform ||
    release.arch !== arch ||
    release.channel !== 'stable'
  ) {
    throw new Error('发布记录与站点目标不匹配')
  }
  const { version, buildNumber, downloadUrl, sha256 } = release
  if (
    typeof version !== 'string' || version.length === 0 ||
    typeof buildNumber !== 'number' || !Number.isInteger(buildNumber) || buildNumber < 1 ||
    typeof downloadUrl !== 'string' ||
    typeof sha256 !== 'string' || !/^[0-9a-f]{64}$/.test(sha256)
  ) {
    throw new Error('发布记录字段无效')
  }
  const url = new URL(downloadUrl)
  if (url.protocol !== 'https:' || url.hostname.length === 0 || url.username || url.password) {
    throw new Error('安装包下载地址无效')
  }
  return { platform, arch, version, buildNumber, downloadUrl, sha256 }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}
