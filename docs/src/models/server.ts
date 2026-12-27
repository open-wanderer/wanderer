export interface Server {
    name: string;
    url: string;
    description: string;
    image: string;
    /** Countries the server is for, or only "World" if it is for everyone. */
    region: string[];
    language: string[];
    /** Most common activities of the server's public trails. */
    category: string[];
    online: boolean | null;
    signupOpen: boolean | null;
    users: number | null;
    publicTrails: number | null;
    demo: boolean;
}
