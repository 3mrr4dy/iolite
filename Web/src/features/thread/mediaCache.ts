/** Mounted rows own their current blobs. Limit what can outlive those rows. */
export class MediaCache {
  private files = new Map<string, Blob>()
  private bytes = 0

  constructor(private readonly limit: number) {}

  get(key: string) {
    return this.files.get(key)
  }

  delete(key: string) {
    const file = this.files.get(key)
    if (file && this.files.delete(key)) this.bytes -= file.size
  }

  keep(key: string, file: Blob) {
    // Two visible rows can finish fetching the same attachment independently.
    this.delete(key)
    if (file.size > this.limit) return
    for (const name of this.files.keys()) {
      if (this.bytes + file.size <= this.limit) break
      this.delete(name)
    }
    this.files.set(key, file)
    this.bytes += file.size
  }
}
