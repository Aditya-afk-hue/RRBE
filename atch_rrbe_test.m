% batch_rrbe_test_full.m
% Complete batch runner for rrbe_full_v2
% - Runs rrbe_full_v2 on a set of images
% - Displays per-image tiled figures (original, pre_enc, encrypted, marked, decrypted, recovered, final)
% - Collects stats and saves CSV
% - Creates & saves 3 graphs: Reserved Pixels, Aux Bytes, PSNR Comparison
%
% Usage: put this script in same folder as rrbe_full_v2.m and images, then run.

clear; clc; close all;

% --- User parameters ---
image_files = { ...
    'cameraman.tif', ...
    'peppers.png', ...
    'rice.png', ...
    'coins.png', ...
    'moon.tif' ...
};

payload_bits = 1500;
enc_key_base  = 12300; % will add i
data_key_base = 54300; % will add i

% Output filenames
csv_out = 'rrbe_batch_results.csv';

reserved_plot_file = 'reserved_pixels.png';
aux_plot_file      = 'aux_bytes.png';
psnr_plot_file     = 'psnr_comparison.png';

% Prepare containers
nImages = numel(image_files);
results = struct('name', cell(1,nImages), 'reserved', [], 'payload', [], 'aux_bytes', [], ...
                 'psnr_dec', [], 'psnr_lsb', [], 'psnr_final', [], 'error', []);

% Ensure rrbe_full_v2 exists
if exist('rrbe_full_v2', 'file') ~= 2
    error('rrbe_full_v2.m not found on MATLAB path. Place rrbe_full_v2.m in the current folder or add its path.');
end

for i = 1:nImages
    imgname = image_files{i};
    results(i).name = imgname;
    results(i).payload = payload_bits;
    fprintf('\n=== Running RRBE on %s ===\n', imgname);
    try
        I = imread(imgname);
    catch ME
        warning('Image %s not found or cannot be read. Skipping. (%s)', imgname, ME.message);
        results(i).error = ME.message;
        continue;
    end

    if ndims(I) == 3
        I = rgb2gray(I);
    end
    I = im2uint8(I);

    try
        % Run RRBE (saves intermediate images as implemented in rrbe_full_v2)
        stats = rrbe_full_v2(I, enc_key_base + i, data_key_base + i, payload_bits);
    catch ME
        warning('rrbe_full_v2 failed for %s: %s', imgname, ME.message);
        results(i).error = ME.message;
        continue;
    end

    % Load saved images (use safe_load helper below)
    pre_enc        = safe_load('pre_encryption_image.png');
    enc            = safe_load('encrypted_image.png');
    marked         = safe_load('marked_encrypted_demo.png');
    dec_after      = safe_load('decrypted_after_embed.png');
    rec_shifted    = safe_load('recovered_before_inverse.png');
    final_restored = safe_load('final_restored.png');

    % --- Display tiled figure for this image ---
    fh = figure('Name', sprintf('RRBE Test - %s', imgname), 'NumberTitle', 'off', 'Units','normalized','Position',[0.05 0.1 0.9 0.7]);
    t = tiledlayout(2,4,'TileSpacing','compact','Padding','compact');

    nexttile; imshow(I, []); title('Original Image');

    nexttile; imshow(pre_enc, []); title('Pre-Encrypted (Shifted)');

    nexttile; imshow(enc, []); title('Encrypted Image');

    nexttile; imshow(marked, []); title('Marked Encrypted (Data-Hider)');

    nexttile; imshow(dec_after, []); title('Decrypted After Embedding');

    nexttile; imshow(rec_shifted, []); title('Recovered Before Inverse');

    nexttile; imshow(final_restored, []); title('Final Restored Image');

    % PSNR / stats panel
    nexttile;
    txt = { ...
        sprintf('Payload: %d bits', payload_bits), ...
        sprintf('Reserved: %d', stats.reserved_count), ...
        sprintf('Aux Bytes: %d', stats.aux_bytes_owner), ...
        sprintf('PSNR After Decrypt: %.4f dB', stats.psnr_after_decrypt), ...
        sprintf('PSNR After LSB Restore: %.4f dB', stats.psnr_after_lsb_restore), ...
        sprintf('PSNR Final Restored: %s', num2str(stats.psnr_final_restored, '%.4f')) ...
        };
    text(0.05, 0.9, txt, 'FontSize', 11, 'Units', 'normalized', 'VerticalAlignment', 'top', 'Interpreter','none');
    axis off;

    % Save per-image figure (optional). Uncomment to save:
    % saveas(fh, sprintf('rrbe_tile_%s.png', imgname));

    % --- Store stats in results array ---
    results(i).reserved = stats.reserved_count;
    results(i).aux_bytes = stats.aux_bytes_owner;
    results(i).psnr_dec = stats.psnr_after_decrypt;
    results(i).psnr_lsb = stats.psnr_after_lsb_restore;
    results(i).psnr_final = stats.psnr_final_restored;
    results(i).error = '';

    drawnow;
end

% Convert results to table for saving
names = {results.name}';
reserved = [results.reserved]';
payloads = [results.payload]';
auxb = [results.aux_bytes]';
psnr_dec = [results.psnr_dec]';
psnr_lsb = [results.psnr_lsb]';
psnr_final = [results.psnr_final]';
errors = {results.error}';

T = table(names, reserved, payloads, auxb, psnr_dec, psnr_lsb, psnr_final, errors, ...
    'VariableNames', {'Image', 'ReservedPixels', 'PayloadBits', 'AuxBytes', 'PSNR_After_Decrypt', 'PSNR_After_LSB_Restore', 'PSNR_Final', 'Error'});

% Save CSV
try
    writetable(T, csv_out);
    fprintf('\nSaved results table to %s\n', csv_out);
catch
    warning('Failed to save CSV file %s', csv_out);
end

% ----------------- Create & save summary plots -----------------

% 1) Reserved Pixels bar chart
figure('Name','Reserved Pixels','NumberTitle','off');
bar(reserved);
xticks(1:nImages); xticklabels(names);
xtickangle(45);
xlabel('Image'); ylabel('Reserved Pixels');
title('Reserved Pixels for Each Image');
grid on;
set(gcf,'Position',[100 100 900 450]);
saveas(gcf, reserved_plot_file);
fprintf('Saved reserved pixels plot to %s\n', reserved_plot_file);

% 2) Auxiliary Bytes bar chart
figure('Name','Aux Bytes','NumberTitle','off');
bar(auxb);
xticks(1:nImages); xticklabels(names);
xtickangle(45);
xlabel('Image'); ylabel('Aux Bytes');
title('Auxiliary Bytes for Each Image');
grid on;
set(gcf,'Position',[100 100 900 450]);
saveas(gcf, aux_plot_file);
fprintf('Saved aux bytes plot to %s\n', aux_plot_file);

% 3) PSNR comparison
% For plotting, convert Inf to NaN so the lines don't blow up.
psnr_plot_vals = [psnr_dec; psnr_lsb; psnr_final]';
psnr_plot_vals(isinf(psnr_plot_vals)) = NaN;

figure('Name','PSNR Comparison','NumberTitle','off');
plot(1:nImages, psnr_plot_vals(:,1), '-o', 'LineWidth', 1.6); hold on;
plot(1:nImages, psnr_plot_vals(:,2), '-s', 'LineWidth', 1.6);
plot(1:nImages, psnr_plot_vals(:,3), '-d', 'LineWidth', 1.6);
xticks(1:nImages); xticklabels(names); xtickangle(45);
xlabel('Image'); ylabel('PSNR (dB)');
title('PSNR Comparison for RRBE');
legend('PSNR After Decrypt','PSNR After LSB Restore','PSNR Final (restored)','Location','best');
grid on;
set(gcf,'Position',[100 100 900 450]);
saveas(gcf, psnr_plot_file);
fprintf('Saved PSNR comparison plot to %s\n', psnr_plot_file);

% Annotate which final PSNRs were Inf and display them in command window
inf_idx = find(isinf(psnr_final));
if ~isempty(inf_idx)
    fprintf('\nFinal PSNR was Inf (perfect restoration) for images:\n');
    for k = inf_idx
        fprintf('  - %s\n', names{k});
    end
end

fprintf('\nBatch processing complete.\n');

% ----------------- Helper function -----------------
function I = safe_load(fname)
    % SAFELY read an image if it exists, otherwise return a black fallback image
    if exist(fname, 'file')
        I = imread(fname);
        if ndims(I)==3, I = rgb2gray(I); end
        I = im2uint8(I);
    else
        % fallback - use a 256x256 black patch so figure layout won't crash
        I = zeros(256,256,'uint8');
        warning('%s missing; using fallback black image.', fname);
    end
end
