declare module 'node:sqlite' {
  export interface StatementSync {
    all(...params: any[]): any[];
    get(...params: any[]): any;
    run(...params: any[]): any;
  }
  export class DatabaseSync {
    constructor(path: string, options?: { readOnly?: boolean; open?: boolean; enableForeignKeyConstraints?: boolean });
    prepare(sql: string): StatementSync;
    close(): void;
  }
}
