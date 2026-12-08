// MongoDB seed data for Sylvia-IoT (Kubernetes)
// Idempotent - safe to run multiple times

const guiHost = process.env.GUI_HOST || 'localhost';
const guiPort = process.env.GUI_PORT || '80';
const guiHttpsPort = process.env.GUI_HTTPS_PORT || '443';
const baseUrl = guiPort === '80' ? `http://${guiHost}` : `http://${guiHost}:${guiPort}`;
const httpsBaseUrl = guiHttpsPort === '443' ? `https://${guiHost}` : `https://${guiHost}:${guiHttpsPort}`;

use('sylvia-iot-auth');

db.user.updateOne(
    { userId: 'admin' },
    {
        $setOnInsert: {
            userId: 'admin',
            account: 'admin',
            createdAt: new Date(0),
            modifiedAt: new Date(0),
            verifiedAt: new Date(0),
            expiredAt: null,
            disabledAt: null,
            roles: { admin: true, dev: false },
            password: '27258772d876ffcef7ca2c75d6f4e6bcd81c203bd3e93c0791c736e5a2df4afa',
            salt: 'YsBsou2O',
            name: 'Admin',
            info: {}
        }
    },
    { upsert: true }
);
print('user: admin');

db.client.updateOne(
    { clientId: 'public' },
    {
        $setOnInsert: {
            clientId: 'public',
            createdAt: new Date(0),
            modifiedAt: new Date(0),
            clientSecret: null,
            scopes: [],
            userId: 'admin',
            name: 'Public',
            imageUrl: null
        },
        $set: {
            redirectUris: [
                `${baseUrl}/auth/oauth2/redirect`,
                `${baseUrl}/#/auth/callback`,
                `${httpsBaseUrl}/auth/oauth2/redirect`,
                `${httpsBaseUrl}/#/auth/callback`,
                'http://localhost:1080/auth/oauth2/redirect'
            ]
        }
    },
    { upsert: true }
);
print('client: public');

db.client.updateOne(
    { clientId: 'private' },
    {
        $setOnInsert: {
            clientId: 'private',
            createdAt: new Date(0),
            modifiedAt: new Date(0),
            clientSecret: 'secret',
            scopes: [],
            userId: 'admin',
            name: 'Private',
            imageUrl: null
        },
        $set: {
            redirectUris: [`${baseUrl}/auth/oauth2/redirect`, `${httpsBaseUrl}/auth/oauth2/redirect`]
        }
    },
    { upsert: true }
);
print('client: private');

db.client.updateOne(
    { clientId: 'sylvia-iot-gui' },
    {
        $setOnInsert: {
            clientId: 'sylvia-iot-gui',
            createdAt: new Date(0),
            modifiedAt: new Date(0),
            clientSecret: null,
            scopes: [],
            userId: 'admin',
            name: 'Sylvia-IoT GUI',
            imageUrl: null
        },
        $set: {
            redirectUris: [`${baseUrl}/#/auth/callback`, `${httpsBaseUrl}/#/auth/callback`]
        }
    },
    { upsert: true }
);
print('client: sylvia-iot-gui');

print('MongoDB seed data initialized.');
