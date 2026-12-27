export interface Server {
    name: string;
    url: string;
    description: string;
    image: string;
    region: string[];
    language: string[];
    category: string[];
    online: boolean | null;
    signupOpen: boolean | null;
    users: number | null;
    publicTrails: number | null;
    demo: boolean;
}
