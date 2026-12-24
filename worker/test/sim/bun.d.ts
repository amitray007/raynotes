// The few Bun APIs that the simulation uses. Full Bun types clash with the Worker types.
declare const Bun: {
  CryptoHasher: new (algorithm: 'md5' | 'sha256') => {
    update(data: Uint8Array | string): { digest(encoding: 'hex'): string; digest(): Uint8Array };
  };
  env: Record<string, string | undefined>;
  serve(options: {
    port: number;
    hostname: string;
    maxRequestBodySize?: number;
    fetch(request: Request): Response | Promise<Response>;
  }): { port: number };
};
