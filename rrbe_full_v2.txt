function stats = rrbe_full_v2(orig, enc_key, data_key, payload_bits)
% rrbe_full_v2 - RRBE demo with saving of intermediate images and inverse map
%  - Implements MED predictor, 2x2 BLM, contiguous bit-plane shifting,
%    demo XOR encryption, embedding in reserved LSBs, owner recovery including
%    inverse block reordering to restore original exactly.
%
% Usage:
%   I = imread('cameraman.tif');
%   stats = rrbe_full_v2(I, 12345, 54321, 2000);

if nargin < 4, error('Usage: rrbe_full_v2(orig, enc_key, data_key, payload_bits)'); end

% Input normalization
if ischar(orig) || isstring(orig)
    orig = imread(orig);
end
assert(ndims(orig)==2, 'Only grayscale images supported for demo.');
if ~isa(orig,'uint8'), orig = uint8(round(mat2gray(orig)*255)); end
[M,N] = size(orig);

%% 1) MED predictor and absolute errors
pred = med_predictor(orig);
absErr = abs(double(orig) - double(pred));

%% 2) Block Label Map (2x2)
blkH = 2; blkW = 2;
nBr = floor(M/blkH); nBc = floor(N/blkW);
BLM = zeros(nBr, nBc, 'uint8');
for br = 1:nBr
    for bc = 1:nBc
        rr = (br-1)*blkH + (1:blkH);
        cc = (bc-1)*blkW + (1:blkW);
        block_max = max(absErr(rr,cc), [], 'all');
        if block_max == 0
            l = 8;
        else
            k = find( 2.^(0:7) <= block_max, 1, 'last' );
            if isempty(k), k = 1; end
            k = min(max(k,1),7);
            l = 7 - k;
        end
        BLM(br,bc) = uint8(l);
    end
end
BLM_vec = uint8(BLM(:));

%% 3) Compress BLM
try
    symbols = double(unique(BLM_vec))';
    probs = histcounts(double(BLM_vec), [symbols, max(symbols)+1]);
    probs = probs / sum(probs);
    dict = huffmandict(symbols, probs); %#ok<NASGU>
    blm_bits = huffmanenco(double(BLM_vec), dict);
    blm_bytes = pack_bits_to_bytes(blm_bits);
    blm_method = 'huffman';
catch
    blm_bytes = BLM_vec(:);
    blm_method = 'raw';
end

%% 4) Bit-planes and contiguous reordering (same as before)
bit_planes = zeros(M,N,8,'uint8');
for k = 0:7
    bit_planes(:,:,k+1) = bitget(orig, 8-k); % plane 1 = MSB
end

alpha_blocks = cell(1,8);
blockCount = nBr * nBc;
shifted_planes = bit_planes;

% also store the new_order array per plane so we can inverse later (owner can recompute
% from BLM and therefore we record it here for demonstration)
new_orders = cell(1,8);

for k = 1:8
    ab = false(nBr, nBc);
    for br = 1:nBr
        for bc = 1:nBc
            l = BLM(br,bc);
            if l > (7 - (k-1))
                ab(br,bc) = true;
            end
        end
    end
    flat_ab = ab(:);
    alpha_idx = find(flat_ab);
    beta_idx = find(~flat_ab);
    new_order = [alpha_idx; beta_idx];
    new_orders{k} = new_order; % store it (owner can recompute from BLM)
    % collect original blocks
    plane = bit_planes(:,:,k);
    orig_blocks = cell(blockCount,1);
    idx = 0;
    for br = 1:nBr
        for bc = 1:nBc
            idx = idx + 1;
            rr = (br-1)*blkH + (1:blkH);
            cc = (bc-1)*blkW + (1:blkW);
            orig_blocks{idx} = plane(rr,cc);
        end
    end
    % place blocks into new_plane
    new_plane = zeros(M,N,'uint8');
    for new_pos = 1:blockCount
        src_block = new_order(new_pos);
        tr = ceil(new_pos / nBc);
        tc = new_pos - (tr-1)*nBc;
        rr = (tr-1)*blkH + (1:blkH);
        cc = (tc-1)*blkW + (1:blkW);
        new_plane(rr,cc) = orig_blocks{src_block};
    end
    shifted_planes(:,:,k) = new_plane;
end

% Reconstruct pre_enc
pre_enc = uint8(zeros(M,N));
for k = 1:8
    bit_weight = 2^(8 - (k-1) - 1);
    pre_enc = pre_enc + uint8( shifted_planes(:,:,k) * bit_weight );
end

% Save pre-encryption image for inspection
imwrite(pre_enc, 'pre_encryption_image.png');

%% 5) Owner reserve mask and aux bits
reserve_slack = 128;
AI_bytes = blm_bytes;
AI_len_bits = numel(AI_bytes) * 8;

max_available = numel(pre_enc);
reserve_bits_needed = payload_bits + AI_len_bits + reserve_slack;
reserve_count = min(max_available, reserve_bits_needed);

reserve_mask = false(M*N,1);
reserve_mask(1:reserve_count) = true;
reserve_mask = reshape(reserve_mask, M, N);

aux_positions = find(reserve_mask);
if ~isempty(aux_positions)
    aux_bits = bitand(pre_enc(aux_positions), uint8(1))';
    aux_bytes = pack_bits_to_bytes(double(aux_bits));
else
    aux_bits = [];
    aux_bytes = uint8([]);
end

len_blm = uint32(numel(AI_bytes));
len_aux = uint32(numel(aux_bytes));
AI_all = [ typecast(len_blm,'uint8')'; AI_bytes(:); typecast(len_aux,'uint8')'; aux_bytes(:) ];

owner_aux.owner_AI = AI_all;
owner_aux.reserve_mask = reserve_mask;
owner_aux.BLM = BLM;           % store BLM for owner
owner_aux.new_orders = new_orders; % store per-plane new_order (or owner can recompute)

%% 6) Encryption (demo)
enc_img = demo_stream_xor(pre_enc, enc_key);
imwrite(enc_img, 'encrypted_image.png');

%% 7) Data-hider embed
rng(data_key,'twister');
payload = randi([0 1], 1, payload_bits);
pos = find(reserve_mask);
if payload_bits > numel(pos)
    error('Not enough reserved positions for requested payload.');
end
order = pos(randperm(numel(pos)));
marked_enc = enc_img;
for i = 1:payload_bits
    idxp = order(i);
    marked_enc(idxp) = bitand(marked_enc(idxp), uint8(254));
    marked_enc(idxp) = bitor(marked_enc(idxp), uint8(payload(i)));
end
imwrite(marked_enc, 'marked_encrypted_demo.png');

%% 8) Owner decrypts and extracts payload
dec_after_embed = demo_stream_xor(marked_enc, enc_key);
imwrite(dec_after_embed, 'decrypted_after_embed.png');

rng(data_key,'twister'); order = pos(randperm(numel(pos)));
extracted_bits = zeros(1, payload_bits);
for i = 1:payload_bits
    idxp = order(i);
    extracted_bits(i) = double(bitand(marked_enc(idxp), uint8(1)));
end

% Restore original LSBs using aux_bits (this produces 'LSB-restored' but still shifted)
recovered_shifted = dec_after_embed;
if ~isempty(aux_positions)
    recovered_shifted(aux_positions) = bitand(recovered_shifted(aux_positions), uint8(254));
    one_idx = aux_positions(aux_bits==1);
    if ~isempty(one_idx)
        recovered_shifted(one_idx) = bitor(recovered_shifted(one_idx), uint8(1));
    end
end
imwrite(recovered_shifted, 'recovered_before_inverse.png');

%% 9) Inverse block reordering (OWNER MUST DO THIS) to restore original pre-shifted planes
% We have owner_aux.BLM and owner_aux.new_orders (owner can recompute new_orders from BLM).
recovered_planes_shifted = zeros(M,N,8,'uint8');
for k = 1:8
    % extract shifted plane from recovered_shifted
    recovered_planes_shifted(:,:,k) = bitget(recovered_shifted, 8-(k-1));
end

% invert per-plane mapping: new_orders{k} tells us which original block
% was moved to each target position. We rebuild original blocks array.
reconstructed_planes = zeros(M,N,8,'uint8');
for k = 1:8
    new_order = owner_aux.new_orders{k}; % vector length blockCount
    % collect blocks from shifted plane in target order
    shifted_plane = recovered_planes_shifted(:,:,k);
    shifted_blocks = cell(blockCount,1);
    idx = 0;
    for tr = 1:nBr
        for tc = 1:nBc
            idx = idx + 1;
            rr = (tr-1)*blkH + (1:blkH);
            cc = (tc-1)*blkW + (1:blkW);
            shifted_blocks{idx} = shifted_plane(rr,cc);
        end
    end
    % reconstruct original block list: orig_blocks{source} = shifted_blocks{target_pos}
    orig_blocks = cell(blockCount,1);
    for target_pos = 1:blockCount
        source_idx = new_order(target_pos);
        orig_blocks{source_idx} = shifted_blocks{target_pos};
    end
    % reassemble orig plane in raster order from orig_blocks{1..blockCount}
    orig_plane = zeros(M,N,'uint8');
    pos = 0;
    for br = 1:nBr
        for bc = 1:nBc
            pos = pos + 1;
            rr = (br-1)*blkH + (1:blkH);
            cc = (bc-1)*blkW + (1:blkW);
            orig_plane(rr,cc) = orig_blocks{pos};
        end
    end
    reconstructed_planes(:,:,k) = orig_plane;
end

% Reconstruct final restored image (should match orig exactly)
final_restored = uint8(zeros(M,N));
for k = 1:8
    bit_weight = 2^(8 - (k-1) - 1);
    final_restored = final_restored + uint8( reconstructed_planes(:,:,k) * bit_weight );
end
imwrite(final_restored, 'final_restored.png');

%% 10) Compute PSNRs
psnr_after_decrypt = psnr_calc(dec_after_embed, orig);          % decrypted but not yet LSB-restored/inverse
psnr_after_lsb_restore = psnr_calc(recovered_shifted, orig);   % LSB corrected but still shifted blocks
psnr_final_restored = psnr_calc(final_restored, orig);         % after inverse; should be Inf or very high

stats = struct();
stats.reserved_count = reserve_count;
stats.payload_bits = payload_bits;
stats.aux_bytes_owner = numel(AI_all);
stats.psnr_after_decrypt = psnr_after_decrypt;
stats.psnr_after_lsb_restore = psnr_after_lsb_restore;
stats.psnr_final_restored = psnr_final_restored;
stats.extracted_payload = extracted_bits;
stats.owner_aux = owner_aux;
stats.blm_method = blm_method;

fprintf('RRBE v2 complete. reserved=%d, payload=%d, aux_bytes=%d\n', reserve_count, payload_bits, numel(AI_all));
fprintf('PSNR after decrypt: %.4f dB\n', psnr_after_decrypt);
fprintf('PSNR after LSB restore (shifted): %.4f dB\n', psnr_after_lsb_restore);
fprintf('PSNR final restored: %.4f dB\n', psnr_final_restored);
end

%% ---------------- Helper functions ----------------

function P = med_predictor(I)
[M,N] = size(I);
P = zeros(M,N,'uint8');
for i = 1:M
    for j = 1:N
        if i==1 && j==1
            P(i,j) = I(1,1);
        elseif i==1
            P(i,j) = I(i,j-1);
        elseif j==1
            P(i,j) = I(i-1,j);
        else
            le = double(I(i, j-1)); up = double(I(i-1, j)); ul = double(I(i-1, j-1));
            if ul <= min(le, up)
                val = max(le, up);
            elseif ul >= max(le, up)
                val = min(le, up);
            else
                val = le + up - ul;
            end
            P(i,j) = uint8(max(0,min(255,round(val))));
        end
    end
end
end

function bytes = pack_bits_to_bytes(bits)
if isempty(bits)
    bytes = uint8([]);
    return
end
bits = double(bits(:))';
pad = mod(8 - mod(numel(bits),8), 8);
if pad>0, bits = [bits, zeros(1,pad)]; end
nbytes = numel(bits)/8;
bytes = uint8(zeros(nbytes,1));
for k = 1:nbytes
    chunk = bits((k-1)*8 + (1:8));
    val = 0;
    for b = 1:8
        val = val + chunk(b) * 2^(8-b);
    end
    bytes(k) = uint8(val);
end
end

function out = demo_stream_xor(img, key)
rng(double(key),'twister');
stream = uint8(randi([0,255], size(img)));
out = bitxor(img, stream);
end

function p = psnr_calc(A, ref)
A = double(A); ref = double(ref);
mse = mean((A(:) - ref(:)).^2);
if mse==0, p = Inf; else p = 10*log10((255^2)/mse); end
end
